import Foundation

public struct CompiledURLMatchPattern: Sendable {
    public let rawPattern: String
    private let regex: NSRegularExpression?
    private let matchesAllURLs: Bool

    public init?(pattern: String) {
        self.rawPattern = pattern
        if pattern == "<all_urls>" {
            self.matchesAllURLs = true
            self.regex = nil
            return
        }
        self.matchesAllURLs = false

        guard let compiled = Self.compileChromeMatchPattern(pattern) else {
            return nil
        }
        self.regex = compiled
    }

    public init?(globOrRegexPattern pattern: String) {
        self.rawPattern = pattern
        self.matchesAllURLs = (pattern == "*" || pattern == "<all_urls>")
        if matchesAllURLs {
            self.regex = nil
            return
        }

        if pattern.hasPrefix("/"), pattern.hasSuffix("/"), pattern.count >= 2 {
            let inner = String(pattern.dropFirst().dropLast())
            guard let compiled = try? NSRegularExpression(pattern: inner, options: [.caseInsensitive]) else {
                return nil
            }
            self.regex = compiled
            return
        }

        let escaped = NSRegularExpression.escapedPattern(for: pattern)
            .replacingOccurrences(of: "\\*", with: ".*")
        guard let compiled = try? NSRegularExpression(pattern: "^\(escaped)$", options: [.caseInsensitive]) else {
            return nil
        }
        self.regex = compiled
    }

    public func matches(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" || scheme == "file" || scheme == "ftp"
        else {
            return false
        }
        if matchesAllURLs {
            return true
        }
        guard let regex else { return false }
        let target = url.absoluteString
        let range = NSRange(location: 0, length: (target as NSString).length)
        return regex.firstMatch(in: target, range: range) != nil
    }

    private static func compileChromeMatchPattern(_ pattern: String) -> NSRegularExpression? {
        guard let schemeRange = pattern.range(of: "://") else { return nil }
        let rawScheme = String(pattern[..<schemeRange.lowerBound]).lowercased()
        let rest = String(pattern[schemeRange.upperBound...])

        let schemeRegex: String
        switch rawScheme {
        case "*":
            schemeRegex = "https?"
        case "http", "https", "ftp", "file":
            schemeRegex = NSRegularExpression.escapedPattern(for: rawScheme)
        default:
            return nil
        }

        guard let slashIdx = rest.firstIndex(of: "/") else { return nil }
        let rawHost = String(rest[..<slashIdx])
        let rawPath = String(rest[slashIdx...])

        let hostRegex: String
        if rawScheme == "file" {
            hostRegex = NSRegularExpression.escapedPattern(for: rawHost)
        } else if rawHost == "*" {
            hostRegex = "[^/]+"
        } else if rawHost.hasPrefix("*.") {
            let domain = String(rawHost.dropFirst(2))
            guard !domain.isEmpty, !domain.contains("*") else { return nil }
            hostRegex = "(?:[^/]+\\.)?\(NSRegularExpression.escapedPattern(for: domain))"
        } else {
            guard !rawHost.isEmpty, !rawHost.contains("*") else { return nil }
            hostRegex = NSRegularExpression.escapedPattern(for: rawHost)
        }

        let pathRegex = NSRegularExpression.escapedPattern(for: rawPath)
            .replacingOccurrences(of: "\\*", with: ".*")

        let fullPattern = "^\(schemeRegex)://\(hostRegex)(?::\\d+)?\(pathRegex)$"
        return try? NSRegularExpression(pattern: fullPattern, options: [.caseInsensitive])
    }
}

public enum URLMatchPatternCompiler: Sendable {
    public static func matches(
        url: URL,
        matchPatterns: [String],
        excludeMatches: [String] = [],
        includeGlobs: [String] = [],
        excludeGlobs: [String] = []
    ) -> Bool {
        for exclude in excludeMatches {
            if let compiled = CompiledURLMatchPattern(pattern: exclude), compiled.matches(url) {
                return false
            }
        }
        for excludeGlob in excludeGlobs {
            if let compiled = CompiledURLMatchPattern(globOrRegexPattern: excludeGlob), compiled.matches(url) {
                return false
            }
        }

        let matchedByMatch = matchPatterns.contains { pattern in
            CompiledURLMatchPattern(pattern: pattern)?.matches(url) == true
        }
        let matchedByGlob = !includeGlobs.isEmpty && includeGlobs.contains { glob in
            CompiledURLMatchPattern(globOrRegexPattern: glob)?.matches(url) == true
        }

        if matchPatterns.isEmpty && includeGlobs.isEmpty {
            return false
        }
        if !matchPatterns.isEmpty && !matchedByMatch && !matchedByGlob {
            return false
        }
        if !includeGlobs.isEmpty && !matchedByGlob {
            return false
        }
        return true
    }

    public static func matchesUserStyleSection(_ section: UserStyleSection, url: URL) -> Bool {
        if section.isGlobal {
            return true
        }
        let absolute = url.absoluteString
        if section.urls.contains(absolute) {
            return true
        }
        if section.urlPrefixes.contains(where: { absolute.hasPrefix($0) }) {
            return true
        }
        if let host = url.host?.lowercased() {
            for domain in section.domains {
                let normalized = domain.lowercased()
                if host == normalized || host.hasSuffix(".\(normalized)") {
                    return true
                }
            }
        }
        for pattern in section.regexps {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                let range = NSRange(location: 0, length: (absolute as NSString).length)
                if regex.firstMatch(in: absolute, range: range) != nil {
                    return true
                }
            }
        }
        return false
    }
}
