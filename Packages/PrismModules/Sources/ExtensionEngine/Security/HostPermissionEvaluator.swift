import Foundation
import Observation

public enum HostAccessMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case onClick
    case onSpecificSites
    case onAllSites

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .onClick: return "On Click"
        case .onSpecificSites: return "On Specific Sites"
        case .onAllSites: return "On All Sites"
        }
    }
}

public enum SitePermissionDecision: String, Codable, Sendable, CaseIterable {
    case allow
    case deny
    case ask
}

public enum HostPermissionResult: Sendable, Equatable {
    case allowed
    case needsClickGrant
    case denied(HostPermissionDenialReason)

    public var isAllowed: Bool {
        if case .allowed = self { return true }
        return false
    }
}

public enum HostPermissionDenialReason: String, Sendable, Equatable {
    case missingHost
    case excludedByPattern
    case perSiteDeny
    case patternMismatch
}

public struct ActiveTabGrantKey: Hashable, Sendable {
    public let extensionID: String
    public let tabID: UUID
    public let origin: String

    public init(extensionID: String, tabID: UUID, origin: String) {
        self.extensionID = extensionID
        self.tabID = tabID
        self.origin = origin.lowercased()
    }
}

/// Ephemeral per-tab, per-origin `activeTab` grant store.
/// Grants are invalidated automatically on navigation, tab close, or Incognito lock/backgrounding.
@Observable
@MainActor
public final class ActiveTabGrantStore {
    public private(set) var activeGrants: Set<ActiveTabGrantKey> = []

    public init() {}

    public static func normalizedOrigin(for url: URL?) -> String? {
        guard let url,
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }
        if let port = url.port {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    public func grant(extensionID: String, tabID: UUID, url: URL?) {
        guard let origin = Self.normalizedOrigin(for: url) else { return }
        grant(extensionID: extensionID, tabID: tabID, origin: origin)
    }

    public func grant(extensionID: String, tabID: UUID, origin: String) {
        let key = ActiveTabGrantKey(extensionID: extensionID, tabID: tabID, origin: origin)
        activeGrants.insert(key)
    }

    public func hasGrant(extensionID: String, tabID: UUID, url: URL?) -> Bool {
        guard let origin = Self.normalizedOrigin(for: url) else { return false }
        return hasGrant(extensionID: extensionID, tabID: tabID, origin: origin)
    }

    public func hasGrant(extensionID: String, tabID: UUID, origin: String) -> Bool {
        let key = ActiveTabGrantKey(extensionID: extensionID, tabID: tabID, origin: origin)
        return activeGrants.contains(key)
    }

    public func revoke(extensionID: String, tabID: UUID) {
        activeGrants = activeGrants.filter { !($0.extensionID == extensionID && $0.tabID == tabID) }
    }

    public func revokeAll(forTabID tabID: UUID) {
        activeGrants = activeGrants.filter { $0.tabID != tabID }
    }

    public func revokeAll(forTabIDs tabIDs: [UUID]) {
        let set = Set(tabIDs)
        guard !set.isEmpty else { return }
        activeGrants = activeGrants.filter { !set.contains($0.tabID) }
    }

    public func revokeAll(forOrigin origin: String) {
        let normalized = origin.lowercased()
        activeGrants = activeGrants.filter { $0.origin != normalized }
    }

    public func revokeAll() {
        activeGrants.removeAll()
    }
}

/// Evaluates host permissions with strict precedence:
/// Per-Site Deny -> Per-Site Allow -> `.onClick` / `.onSpecificSites` / `.onAllSites`.
public enum HostPermissionEvaluator: Sendable {
    public static func evaluate(
        url: URL,
        hostAccessMode: HostAccessMode,
        matchPatterns: [String],
        excludePatterns: [String] = [],
        perSiteDecisions: [String: SitePermissionDecision] = [:],
        activeTabGranted: Bool = false
    ) -> HostPermissionResult {
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return .denied(.missingHost)
        }

        // 0. Exclude patterns always take precedence over injection
        if excludePatterns.contains(where: { MatchPatternMatcher.matches(url: url, pattern: $0) }) {
            return .denied(.excludedByPattern)
        }

        // 1. Per-Site Deny (exact host or parent domain match)
        if let decision = resolveSiteDecision(for: host, in: perSiteDecisions) {
            switch decision {
            case .deny:
                return .denied(.perSiteDeny)
            case .allow:
                return .allowed
            case .ask:
                break
            }
        }

        // 2. Host Access Mode
        switch hostAccessMode {
        case .onClick:
            return activeTabGranted ? .allowed : .needsClickGrant

        case .onSpecificSites:
            if activeTabGranted {
                return .allowed
            }
            if matchPatterns.contains(where: { MatchPatternMatcher.matches(url: url, pattern: $0) }) {
                return .allowed
            }
            return .denied(.patternMismatch)

        case .onAllSites:
            return .allowed
        }
    }

    private static func resolveSiteDecision(
        for host: String,
        in decisions: [String: SitePermissionDecision]
    ) -> SitePermissionDecision? {
        if let exact = decisions[host] {
            return exact
        }
        let parts = host.split(separator: ".")
        if parts.count >= 2 {
            let registrable = parts.suffix(2).joined(separator: ".")
            if let domainDecision = decisions[registrable] {
                return domainDecision
            }
        }
        return nil
    }
}

/// Supports WebExtension match patterns (`<all_urls>`, `*://*.example.com/*`, `https://example.com/path/*`)
/// and userscript `@match` / `@include` / `@exclude` glob patterns.
public enum MatchPatternMatcher: Sendable {
    public static func matches(url: URL, pattern rawPattern: String) -> Bool {
        let pattern = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else { return false }

        if pattern == "<all_urls>" || pattern == "*" {
            let scheme = url.scheme?.lowercased() ?? ""
            return scheme == "http" || scheme == "https"
        }

        guard let schemeRange = pattern.range(of: "://") else {
            return globMatch(text: url.absoluteString, pattern: pattern)
        }

        let schemePattern = String(pattern[..<schemeRange.lowerBound]).lowercased()
        let remainder = String(pattern[schemeRange.upperBound...])

        let urlScheme = url.scheme?.lowercased() ?? ""
        if schemePattern == "*" {
            guard urlScheme == "http" || urlScheme == "https" else { return false }
        } else if schemePattern != urlScheme {
            return false
        }

        let hostPattern: String
        let pathPattern: String
        if let slashIndex = remainder.firstIndex(of: "/") {
            hostPattern = String(remainder[..<slashIndex]).lowercased()
            pathPattern = String(remainder[slashIndex...])
        } else {
            hostPattern = remainder.lowercased()
            pathPattern = "/*"
        }

        let urlHost = url.host?.lowercased() ?? ""
        guard matchesHost(urlHost, pattern: hostPattern) else {
            return false
        }

        var urlPath = url.path.isEmpty ? "/" : url.path
        if let query = url.query, !query.isEmpty {
            urlPath += "?\(query)"
        }
        return globMatch(text: urlPath, pattern: pathPattern)
    }

    private static func matchesHost(_ host: String, pattern: String) -> Bool {
        guard !host.isEmpty else { return false }
        if pattern == "*" {
            return true
        }
        if pattern.hasPrefix("*.") {
            let base = String(pattern.dropFirst(2))
            return host == base || host.hasSuffix(".\(base)")
        }
        return host == pattern
    }

    private static func globMatch(text: String, pattern: String) -> Bool {
        if pattern == "*" || pattern == "/*" {
            return true
        }
        let escaped = NSRegularExpression.escapedPattern(for: pattern)
            .replacingOccurrences(of: "\\*", with: ".*")
        let regexPattern = "^\(escaped)$"
        guard let regex = try? NSRegularExpression(pattern: regexPattern, options: [.caseInsensitive]) else {
            return false
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }
}
