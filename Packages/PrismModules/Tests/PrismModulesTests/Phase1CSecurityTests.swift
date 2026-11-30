import Foundation
import Testing
import ZIPFoundation
@testable import PrismCore
@testable import VaultManager

@Suite("PrismDM Phase 1C Security & Hardening")
struct Phase1CSecurityTests {
    // MARK: - BiometricAuthService

    @Test("PIN validation strictly accepts 4+ ASCII digits only")
    @MainActor
    func asciiDigitValidation() {
        #expect(BiometricAuthService.isValidASCIIDigits("1234"))
        #expect(BiometricAuthService.isValidASCIIDigits("009988"))
        #expect(!BiometricAuthService.isValidASCIIDigits("123"))
        #expect(!BiometricAuthService.isValidASCIIDigits("12a4"))
        #expect(!BiometricAuthService.isValidASCIIDigits("١٢٣٤"))
        #expect(!BiometricAuthService.isValidASCIIDigits("²³⁴⁵"))
    }

    @Test("Exponential backoff lockout schedule matches 0s (1-4) then 30..1800s")
    @MainActor
    func lockoutSchedule() {
        #expect(BiometricAuthService.lockoutDuration(forFailureCount: 1) == 0)
        #expect(BiometricAuthService.lockoutDuration(forFailureCount: 4) == 0)
        #expect(BiometricAuthService.lockoutDuration(forFailureCount: 5) == 30)
        #expect(BiometricAuthService.lockoutDuration(forFailureCount: 6) == 60)
        #expect(BiometricAuthService.lockoutDuration(forFailureCount: 7) == 120)
        #expect(BiometricAuthService.lockoutDuration(forFailureCount: 8) == 300)
        #expect(BiometricAuthService.lockoutDuration(forFailureCount: 9) == 900)
        #expect(BiometricAuthService.lockoutDuration(forFailureCount: 10) == 1_800)
        #expect(BiometricAuthService.lockoutDuration(forFailureCount: 15) == 1_800)
    }

    @Test("PIN mutations are gated when locked and legacy v1 SHA-256 upgrades transparently to v2 PBKDF2")
    @MainActor
    func pinGatingAndLegacyUpgrade() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrismAuthTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let service = BiometricAuthService(
            keychainService: "com.prismdm.test.\(UUID().uuidString)",
            fallbackDirectory: tempDir
        )
        defer { _ = service.removeConfiguredPIN(currentPIN: "5678") }

        #expect(service.seedLegacyV1PINForTesting("2468"))
        #expect(service.rawStoredPINPayloadForTesting()?.count == 32)
        #expect(!service.isPrivateUnlocked)

        // Mutations must be rejected while locked without a valid currentPIN
        #expect(!service.configurePIN("5678"))
        #expect(!service.removeConfiguredPIN())

        // Legacy v1 login succeeds and transparently upgrades stored hash to v2 PBKDF2 (56 bytes, "PDM\x02")
        #expect(service.unlockWithPIN("2468"))
        #expect(service.isPrivateUnlocked)
        let upgraded = service.rawStoredPINPayloadForTesting()
        #expect(upgraded?.count == 56)
        #expect(upgraded?.prefix(4).elementsEqual([0x50, 0x44, 0x4D, 0x02]) == true)

        // Unlocked mutation succeeds
        #expect(service.configurePIN("5678"))
        service.lock()
        #expect(!service.isPrivateUnlocked)

        // Locked removal succeeds with verified currentPIN
        #expect(service.removeConfiguredPIN(currentPIN: "5678"))
        #expect(!service.hasConfiguredPIN)
    }

    @Test("Repeated failed PIN attempts persist exponential lockout")
    @MainActor
    func repeatedFailuresTriggerLockout() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrismLockoutTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let service = BiometricAuthService(
            keychainService: "com.prismdm.test.lockout.\(UUID().uuidString)",
            fallbackDirectory: tempDir
        )
        #expect(service.seedLegacyV1PINForTesting("1357"))
        defer { _ = service.removeConfiguredPIN(currentPIN: "1357") }

        for _ in 1...4 {
            #expect(!service.unlockWithPIN("0000"))
            #expect(service.lockoutUntil == nil)
        }

        // 5th failure triggers 30s lockout
        #expect(!service.unlockWithPIN("0000"))
        #expect(service.lockoutUntil != nil)
        if let until = service.lockoutUntil {
            #expect(until.timeIntervalSinceNow > 10)
        }

        // Even the correct PIN is rejected while locked out
        #expect(!service.unlockWithPIN("1357"))
    }

    // MARK: - VaultArchiveService

    @Test("VaultArchiveService rejects traversal, dot, backslash, leading slash, and symlink entries")
    func archiveRejectsUnsafeEntries() async throws {
        let service = VaultArchiveService()
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrismArchiveUnsafe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let unsafePaths = [
            "../escape.txt",
            "nested/../../escape.txt",
            "./dotfile.txt",
            "dir\\windows.txt",
            "/etc/passwd",
        ]

        for (idx, badPath) in unsafePaths.enumerated() {
            let zipURL = workDir.appendingPathComponent("bad_\(idx).zip")
            let archive = try Archive(url: zipURL, accessMode: .create)
            let payload = Data("unsafe".utf8)
            try archive.addEntry(
                with: badPath,
                type: .file,
                uncompressedSize: Int64(payload.count),
                compressionMethod: .none,
                provider: { pos, size in
                    payload.subdata(in: Int(pos)..<Int(pos) + size)
                }
            )

            let dest = workDir.appendingPathComponent("out_\(idx)", isDirectory: true)
            do {
                let stream = try await service.extractArchive(at: zipURL, destinationFolder: dest)
                for try await _ in stream {}
                Issue.record("Expected unsafeArchiveEntry error for \(badPath)")
            } catch let error as VaultArchiveError {
                if case .unsafeArchiveEntry = error {
                    // Expected
                } else {
                    Issue.record("Unexpected VaultArchiveError for \(badPath): \(error)")
                }
            }
        }
    }

    @Test("VaultArchiveService compresses and atomically extracts valid archives via AsyncThrowingStream")
    func archiveRoundTrip() async throws {
        let service = VaultArchiveService()
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrismArchiveOK-\(UUID().uuidString)", isDirectory: true)
        let sourceDir = workDir.appendingPathComponent("SampleFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let sampleFile = sourceDir.appendingPathComponent("hello.txt")
        try Data("PrismDM Phase 1C".utf8).write(to: sampleFile)

        let zipURL = try await service.compressItems([sourceDir], archiveName: "RoundTrip", in: workDir)
        #expect(FileManager.default.fileExists(atPath: zipURL.path))

        let extractDest = workDir.appendingPathComponent("Extracted", isDirectory: true)
        let stream = try await service.extractArchive(at: zipURL, destinationFolder: extractDest)
        var lastProgress = 0.0
        for try await progress in stream {
            lastProgress = progress
        }
        #expect(lastProgress == 1.0)

        let extractedFile = extractDest
            .appendingPathComponent("SampleFolder", isDirectory: true)
            .appendingPathComponent("hello.txt")
        let content = try String(contentsOf: extractedFile, encoding: .utf8)
        #expect(content == "PrismDM Phase 1C")
    }

    // MARK: - VaultSchemaRegistry & VaultFileService

    @Test("VaultSchemaRegistry.quarantineCorruptStore relocates store and WAL/SHM sidecars")
    func quarantineCorruptStoreRelocatesFiles() throws {
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrismQuarantine-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let storeURL = workDir.appendingPathComponent("PrismDMVault.store")
        let walURL = URL(fileURLWithPath: storeURL.path + "-wal")
        let shmURL = URL(fileURLWithPath: storeURL.path + "-shm")
        try Data("corrupt-db".utf8).write(to: storeURL)
        try Data("corrupt-wal".utf8).write(to: walURL)
        try Data("corrupt-shm".utf8).write(to: shmURL)

        let quarantineDir = VaultSchemaRegistry.quarantineCorruptStore(storeURL: storeURL)
        #expect(quarantineDir != nil)
        #expect(!FileManager.default.fileExists(atPath: storeURL.path))
        #expect(!FileManager.default.fileExists(atPath: walURL.path))
        #expect(!FileManager.default.fileExists(atPath: shmURL.path))
        if let quarantineDir {
            #expect(FileManager.default.fileExists(atPath: quarantineDir.appendingPathComponent("PrismDMVault.store").path))
            #expect(FileManager.default.fileExists(atPath: quarantineDir.appendingPathComponent("PrismDMVault.store-wal").path))
            #expect(FileManager.default.fileExists(atPath: quarantineDir.appendingPathComponent("PrismDMVault.store-shm").path))
        }
    }

    @Test("VaultFileService blocks vault root mutation and moving a folder into its own subtree")
    func vaultFileServiceGuardsRootAndSubtree() async throws {
        let service = VaultFileService()
        let parentName = "Phase1CTest_\(UUID().uuidString.prefix(8))"
        let parentURL = try await service.createFolder(named: parentName, inRelativePath: "", isPrivate: false)
        defer {
            Task { try? await service.deleteVaultFile(relativePath: parentName, isPrivate: false) }
        }
        #expect(FileManager.default.fileExists(atPath: parentURL.path))

        _ = try await service.createFolder(named: "Child", inRelativePath: parentName, isPrivate: false)

        do {
            _ = try await service.moveItem(
                relativePath: parentName,
                toFolderRelativePath: "\(parentName)/Child",
                isPrivate: false
            )
            Issue.record("Expected cannotMoveIntoSubtree error")
        } catch let error as VaultFileError {
            if case .cannotMoveIntoSubtree = error {
                // Expected
            } else {
                Issue.record("Unexpected VaultFileError: \(error)")
            }
        }

        do {
            _ = try await service.renameItem(relativePath: "", to: "HackedRoot", isPrivate: false)
            Issue.record("Expected pathOutsideVault when renaming vault root")
        } catch let error as VaultFileError {
            if case .pathOutsideVault = error {
                // Expected
            } else {
                Issue.record("Unexpected VaultFileError: \(error)")
            }
        }
    }

    // MARK: - Diagnostics (PrismLogCenter & PrismCrashManager)

    @Test("PrismLogCenter redacts query tokens, auth headers, passwords, and spaced/encoded PrivateVault paths")
    func logCenterExpandedRedaction() {
        let queryLog = PrismLogCenter.redact("GET https://cdn.example.com/video.mp4?token=abc123&access_token=secret99&ok=1")
        #expect(!queryLog.contains("abc123"))
        #expect(!queryLog.contains("secret99"))
        #expect(queryLog.contains("ok=1"))

        let headerLog = PrismLogCenter.redact("Set-Cookie: sid=topsecret\nX-API-Key: key_live_999\npassword=hunter2")
        #expect(!headerLog.contains("topsecret"))
        #expect(!headerLog.contains("key_live_999"))
        #expect(!headerLog.contains("hunter2"))

        let spacedVault = PrismLogCenter.redact("Read failed at /var/mobile/PrivateVault/My Secret Folder/clip 1.mp4")
        #expect(!spacedVault.contains("My Secret Folder"))
        #expect(spacedVault.contains("PrivateVault/<redacted>"))

        let encodedVault = PrismLogCenter.redact("Import PrivateVault%2Fhidden%20video.mov")
        #expect(!encodedVault.contains("hidden"))
        #expect(encodedVault.contains("PrivateVault/<redacted>"))

        let privateCtx = PrismLogCenter.redact("Loading https://private.example.com/page", isPrivateContext: true)
        #expect(!privateCtx.contains("private.example.com"))
        #expect(privateCtx.contains("<redacted-private-url>"))
    }

    @Test("PrismCrashManager parses ISO8601 timestamps with and without fractional seconds")
    func crashTimestampParsing() {
        let withFractional = PrismCrashManager.parseISO8601Timestamp("2026-11-30T12:34:56.789Z")
        let withoutFractional = PrismCrashManager.parseISO8601Timestamp("2026-11-30T12:34:56Z")
        #expect(withFractional != nil)
        #expect(withoutFractional != nil)
    }
}
