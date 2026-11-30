import CommonCrypto
import CryptoKit
import Foundation
import LocalAuthentication
import Observation
import Security

@Observable
@MainActor
public final class BiometricAuthService {
    public static let shared = BiometricAuthService()

    public private(set) var isPrivateUnlocked = false
    public private(set) var biometryType: LABiometryType = .none
    public private(set) var hasConfiguredPIN = false
    public private(set) var lastErrorMessage: String?
    public private(set) var lockoutUntil: Date?

    private let keychainService: String
    private let keychainAccount = "private-vault-pin-hash"
    private let lockoutAccount = "private-vault-pin-lockout"
    private let fallbackDirectoryOverride: URL?
    private let pinSaltPrefix = "prismdm.v1.pin."

    private static let v2Magic: [UInt8] = [0x50, 0x44, 0x4D, 0x02] // "PDM\x02"
    private static let pbkdf2Iterations: UInt32 = 210_000
    private static let saltLength = 16
    private static let derivedKeyLength = 32
    private static let v2PayloadLength = v2Magic.count + 4 + saltLength + derivedKeyLength

    private struct PINLockoutState: Codable, Sendable {
        var failedAttempts: Int
        var lockoutUntilTimestamp: TimeInterval?
    }

    public convenience init() {
        self.init(keychainService: "com.prismdm.ios.vault.pin", fallbackDirectory: nil)
    }

    internal init(keychainService: String, fallbackDirectory: URL?) {
        self.keychainService = keychainService
        self.fallbackDirectoryOverride = fallbackDirectory
        refreshCapabilities()
    }

    public func refreshCapabilities() {
        let context = LAContext()
        var error: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        biometryType = context.biometryType
        hasConfiguredPIN = readSecureData(account: keychainAccount) != nil
        refreshLockoutState()
    }

    public var biometryLabel: String {
        switch biometryType {
        case .faceID:
            return "Face ID"
        case .touchID:
            return "Touch ID"
        case .opticID:
            return "Optic ID"
        case .none:
            return "Device Passcode"
        @unknown default:
            return "Biometrics"
        }
    }

    public var biometryIconName: String {
        switch biometryType {
        case .faceID:
            return "faceid"
        case .touchID:
            return "touchid"
        case .opticID:
            return "opticid"
        case .none:
            return "lock.fill"
        @unknown default:
            return "lock.shield.fill"
        }
    }

    public func lock() {
        isPrivateUnlocked = false
        lastErrorMessage = nil
    }

    @discardableResult
    public func authenticate(reason: String = "Unlock PrismDM Private Vault & Incognito Tabs") async -> Bool {
        lastErrorMessage = nil
        let context = LAContext()
        context.localizedFallbackTitle = "Use Passcode"

        var authError: NSError?
        let policy: LAPolicy
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &authError) {
            policy = .deviceOwnerAuthentication
        } else if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) {
            policy = .deviceOwnerAuthentication
        } else {
            lastErrorMessage = authError?.localizedDescription ?? "Biometric or passcode authentication is unavailable."
            return false
        }

        do {
            let success = try await context.evaluatePolicy(policy, localizedReason: reason)
            if success {
                isPrivateUnlocked = true
                clearLockoutState()
            }
            return success
        } catch {
            lastErrorMessage = error.localizedDescription
            return false
        }
    }

    public func configurePIN(_ pin: String, currentPIN: String? = nil) -> Bool {
        guard authorizePINMutation(currentPIN: currentPIN) else {
            return false
        }

        let trimmed = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidASCIIDigits(trimmed) else {
            lastErrorMessage = "PIN must be at least 4 ASCII digits (0-9)."
            return false
        }

        guard let digest = hashPINv2(trimmed) else {
            lastErrorMessage = "Unable to derive secure PIN hash."
            return false
        }

        let saved = saveSecureData(digest, account: keychainAccount)
        hasConfiguredPIN = saved
        if !saved {
            lastErrorMessage = "Unable to store PIN securely."
        } else {
            clearLockoutState()
            lastErrorMessage = nil
        }
        return saved
    }

    @discardableResult
    public func unlockWithPIN(_ pin: String) -> Bool {
        if let remaining = activeLockoutRemainingSeconds() {
            lastErrorMessage = "Too many failed PIN attempts. Try again in \(remaining)s."
            return false
        }

        guard let stored = readSecureData(account: keychainAccount) else {
            lastErrorMessage = "No custom PIN is configured."
            return false
        }

        let trimmed = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidASCIIDigits(trimmed) else {
            recordFailedPINAttempt()
            return false
        }

        let verification = verifyPIN(trimmed, against: stored)
        if verification.matched {
            if verification.needsLegacyUpgrade, let upgraded = hashPINv2(trimmed) {
                _ = saveSecureData(upgraded, account: keychainAccount)
            }
            clearLockoutState()
            isPrivateUnlocked = true
            lastErrorMessage = nil
            return true
        }

        recordFailedPINAttempt()
        return false
    }

    @discardableResult
    public func removeConfiguredPIN(currentPIN: String? = nil) -> Bool {
        guard authorizePINMutation(currentPIN: currentPIN) else {
            return false
        }

        deleteSecureData(account: keychainAccount)
        clearLockoutState()
        hasConfiguredPIN = false
        lastErrorMessage = nil
        return true
    }

    // MARK: - Authorization & Lockout Helpers

    internal static func isValidASCIIDigits(_ value: String) -> Bool {
        value.count >= 4 && value.utf8.allSatisfy { (0x30...0x39).contains($0) }
    }

    internal static func lockoutDuration(forFailureCount count: Int) -> TimeInterval {
        switch count {
        case ...4:
            return 0
        case 5:
            return 30
        case 6:
            return 60
        case 7:
            return 120
        case 8:
            return 300
        case 9:
            return 900
        default:
            return 1_800
        }
    }

    private func authorizePINMutation(currentPIN: String?) -> Bool {
        if isPrivateUnlocked {
            return true
        }

        if let remaining = activeLockoutRemainingSeconds() {
            lastErrorMessage = "Too many failed PIN attempts. Try again in \(remaining)s."
            return false
        }

        guard let currentPIN, !currentPIN.isEmpty else {
            lastErrorMessage = "Unlock Private Vault or provide your current PIN first."
            return false
        }

        guard let stored = readSecureData(account: keychainAccount) else {
            lastErrorMessage = "Unlock Private Vault before configuring a PIN."
            return false
        }

        let trimmedCurrent = currentPIN.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidASCIIDigits(trimmedCurrent) else {
            recordFailedPINAttempt()
            return false
        }

        let verification = verifyPIN(trimmedCurrent, against: stored)
        if verification.matched {
            clearLockoutState()
            return true
        }

        recordFailedPINAttempt()
        return false
    }

    private func activeLockoutRemainingSeconds(now: Date = Date()) -> Int? {
        refreshLockoutState(now: now)
        guard let until = lockoutUntil, until > now else {
            return nil
        }
        return max(1, Int(ceil(until.timeIntervalSince(now))))
    }

    private func refreshLockoutState(now: Date = Date()) {
        guard let state = loadLockoutState() else {
            lockoutUntil = nil
            return
        }
        if let ts = state.lockoutUntilTimestamp {
            let until = Date(timeIntervalSince1970: ts)
            lockoutUntil = until > now ? until : nil
        } else {
            lockoutUntil = nil
        }
    }

    private func recordFailedPINAttempt(now: Date = Date()) {
        var state = loadLockoutState() ?? PINLockoutState(failedAttempts: 0, lockoutUntilTimestamp: nil)
        state.failedAttempts += 1
        let delay = Self.lockoutDuration(forFailureCount: state.failedAttempts)
        if delay > 0 {
            let until = now.addingTimeInterval(delay)
            state.lockoutUntilTimestamp = until.timeIntervalSince1970
            lockoutUntil = until
            lastErrorMessage = "Incorrect PIN. Locked out for \(Int(delay))s."
        } else {
            state.lockoutUntilTimestamp = nil
            lockoutUntil = nil
            lastErrorMessage = "Incorrect PIN. Try again."
        }
        saveLockoutState(state)
    }

    private func clearLockoutState() {
        lockoutUntil = nil
        deleteSecureData(account: lockoutAccount)
    }

    private func loadLockoutState() -> PINLockoutState? {
        guard let data = readSecureData(account: lockoutAccount) else { return nil }
        return try? JSONDecoder().decode(PINLockoutState.self, from: data)
    }

    private func saveLockoutState(_ state: PINLockoutState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        _ = saveSecureData(data, account: lockoutAccount)
    }

    // MARK: - PBKDF2-HMAC-SHA256 & Legacy v1 Hashing Helpers

    private func hashPINv2(_ pin: String) -> Data? {
        var salt = Data(count: Self.saltLength)
        let randomStatus = salt.withUnsafeMutableBytes { buf -> OSStatus in
            guard let base = buf.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, Self.saltLength, base)
        }
        guard randomStatus == errSecSuccess else { return nil }

        guard let derived = derivePBKDF2Key(
            pin: pin,
            salt: salt,
            iterations: Self.pbkdf2Iterations
        ) else {
            return nil
        }

        var payload = Data(capacity: Self.v2PayloadLength)
        payload.append(contentsOf: Self.v2Magic)
        var bigEndianIterations = Self.pbkdf2Iterations.bigEndian
        withUnsafeBytes(of: &bigEndianIterations) { payload.append(contentsOf: $0) }
        payload.append(salt)
        payload.append(derived)
        return payload
    }

    private func derivePBKDF2Key(pin: String, salt: Data, iterations: UInt32) -> Data? {
        let passwordBytes = Array(pin.utf8)
        var derivedKey = Data(count: Self.derivedKeyLength)

        let status = derivedKey.withUnsafeMutableBytes { derivedBuf -> Int32 in
            guard let derivedPtr = derivedBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                return Int32(kCCParamError)
            }
            return passwordBytes.withUnsafeBytes { pwBuf -> Int32 in
                let pwPtr = pwBuf.baseAddress?.assumingMemoryBound(to: CChar.self)
                return salt.withUnsafeBytes { saltBuf -> Int32 in
                    let saltPtr = saltBuf.baseAddress?.assumingMemoryBound(to: UInt8.self)
                    return CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pwPtr,
                        passwordBytes.count,
                        saltPtr,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        iterations,
                        derivedPtr,
                        Self.derivedKeyLength
                    )
                }
            }
        }

        return status == kCCSuccess ? derivedKey : nil
    }

    private func verifyPIN(_ pin: String, against stored: Data) -> (matched: Bool, needsLegacyUpgrade: Bool) {
        if stored.count == Self.v2PayloadLength && stored.prefix(Self.v2Magic.count).elementsEqual(Self.v2Magic) {
            let iterStart = Self.v2Magic.count
            let saltStart = iterStart + 4
            let keyStart = saltStart + Self.saltLength

            let iterBytes = stored[iterStart..<saltStart]
            let iterations = iterBytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            guard iterations > 0 else { return (false, false) }

            let salt = Data(stored[saltStart..<keyStart])
            let expectedKey = Data(stored[keyStart..<Self.v2PayloadLength])
            guard let candidateKey = derivePBKDF2Key(pin: pin, salt: salt, iterations: iterations) else {
                return (false, false)
            }
            return (constantTimeEqual(expectedKey, candidateKey), false)
        }

        // Transparent legacy v1 SHA-256 verification
        if stored.count == 32 {
            let legacyCandidate = hashLegacyPINv1(pin)
            if constantTimeEqual(stored, legacyCandidate) {
                return (true, true)
            }
        }

        return (false, false)
    }

    private func hashLegacyPINv1(_ pin: String) -> Data {
        let input = Data((pinSaltPrefix + pin).utf8)
        return Data(SHA256.hash(data: input))
    }

    private func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            diff |= a ^ b
        }
        return diff == 0
    }

    // MARK: - Keychain & Unsigned/LiveContainer Fallback Storage

    private func saveSecureData(_ data: Data, account: String) -> Bool {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: account,
        ]
        let attributesToUpdate: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            deleteFallbackFile(account: account)
            return true
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            addQuery[kSecValueData] = data
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                deleteFallbackFile(account: account)
                return true
            }
            if addStatus == errSecMissingEntitlement {
                return writeFallbackFile(data, account: account)
            }
            return false
        }

        if updateStatus == errSecMissingEntitlement {
            return writeFallbackFile(data, account: account)
        }

        return false
    }

    private func readSecureData(account: String) -> Data? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return data
        }
        if status == errSecMissingEntitlement || status == errSecItemNotFound {
            return readFallbackFile(account: account)
        }
        return nil
    }

    private func deleteSecureData(account: String) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: account,
        ]
        _ = SecItemDelete(query as CFDictionary)
        deleteFallbackFile(account: account)
    }

    private func fallbackDirectoryURL() -> URL? {
        if let override = fallbackDirectoryOverride {
            return override
        }
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return support.appendingPathComponent("PrismDM", isDirectory: true)
    }

    private func fallbackFileURL(account: String) -> URL? {
        guard let dir = fallbackDirectoryURL() else { return nil }
        let safeName = "\(keychainService)_\(account).bin"
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return dir.appendingPathComponent(safeName, isDirectory: false)
    }

    private func writeFallbackFile(_ data: Data, account: String) -> Bool {
        guard let dir = fallbackDirectoryURL(), let fileURL = fallbackFileURL(account: account) else {
            return false
        }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var excludedDir = dir
            var rv = URLResourceValues()
            rv.isExcludedFromBackup = true
            try? excludedDir.setResourceValues(rv)

            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
            var excludedFile = fileURL
            try? excludedFile.setResourceValues(rv)
            return true
        } catch {
            return false
        }
    }

    private func readFallbackFile(account: String) -> Data? {
        guard let fileURL = fallbackFileURL(account: account),
              FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }
        return try? Data(contentsOf: fileURL)
    }

    private func deleteFallbackFile(account: String) {
        guard let fileURL = fallbackFileURL(account: account),
              FileManager.default.fileExists(atPath: fileURL.path) else {
            return
        }
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: - Testing Helpers

    internal func seedLegacyV1PINForTesting(_ pin: String) -> Bool {
        let digest = hashLegacyPINv1(pin)
        let saved = saveSecureData(digest, account: keychainAccount)
        hasConfiguredPIN = saved
        return saved
    }

    internal func rawStoredPINPayloadForTesting() -> Data? {
        readSecureData(account: keychainAccount)
    }
}
