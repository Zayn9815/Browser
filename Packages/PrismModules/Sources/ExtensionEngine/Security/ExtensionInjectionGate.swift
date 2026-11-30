import Foundation

public enum InjectionBlockReason: String, Sendable, Equatable, Codable {
    case emptyOrMissingURL
    case blockedScheme
    case unsupportedScheme
    case googleSignInSheet
    case protectedAuthHost
    case incognitoNotAllowed
}

public enum InjectionGateDecision: Sendable, Equatable {
    case allowed
    case blocked(InjectionBlockReason)

    public var isAllowed: Bool {
        if case .allowed = self { return true }
        return false
    }
}

/// Fail-closed injection gate preventing extension scripts from running on internal schemes,
/// authentication sheets/hosts, or Incognito tabs without explicit opt-in.
public enum ExtensionInjectionGate: Sendable {
    public static let blockedSchemes: Set<String> = [
        "about",
        "prism-ext",
        "prismdm",
        "file",
        "data",
        "blob",
        "javascript",
    ]

    public static let allowedSchemes: Set<String> = [
        "http",
        "https",
    ]

    public static let protectedAuthHosts: Set<String> = [
        "accounts.google.com",
        "myaccount.google.com",
        "appleid.apple.com",
        "idmsa.apple.com",
    ]

    public static func evaluate(
        url: URL?,
        isIncognito: Bool,
        allowInIncognito: Bool,
        isGoogleSignInSheet: Bool = false
    ) -> InjectionGateDecision {
        if isGoogleSignInSheet {
            return .blocked(.googleSignInSheet)
        }

        if isIncognito && !allowInIncognito {
            return .blocked(.incognitoNotAllowed)
        }

        guard let url, let rawScheme = url.scheme?.lowercased(), !rawScheme.isEmpty else {
            return .blocked(.emptyOrMissingURL)
        }

        if blockedSchemes.contains(rawScheme) {
            return .blocked(.blockedScheme)
        }

        guard allowedSchemes.contains(rawScheme) else {
            return .blocked(.unsupportedScheme)
        }

        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return .blocked(.emptyOrMissingURL)
        }

        if isProtectedAuthHost(host) {
            return .blocked(.protectedAuthHost)
        }

        return .allowed
    }

    public static func isAllowed(
        url: URL?,
        isIncognito: Bool,
        allowInIncognito: Bool,
        isGoogleSignInSheet: Bool = false
    ) -> Bool {
        evaluate(
            url: url,
            isIncognito: isIncognito,
            allowInIncognito: allowInIncognito,
            isGoogleSignInSheet: isGoogleSignInSheet
        ).isAllowed
    }

    public static func isProtectedAuthHost(_ rawHost: String) -> Bool {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty else { return false }
        for authHost in protectedAuthHosts {
            if host == authHost || host.hasSuffix(".\(authHost)") {
                return true
            }
        }
        return false
    }
}
