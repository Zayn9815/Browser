import Foundation

public enum UserScriptParser: Sendable {
    public static func parse(source: String, defaultFileName: String = "script.user.js") throws -> UserScriptMetadata {
        let lines = source.components(separatedBy: .newlines)
        guard let startIdx = lines.firstIndex(where: { $0.contains("==UserScript==") }),
              let endIdx = lines[startIdx...].firstIndex(where: { $0.contains("==/UserScript==") }),
              endIdx > startIdx
        else {
            throw ExtensionEngineError.invalidUserScript("Missing // ==UserScript== metadata block.")
        }

        var name: String?
        var namespace: String?
        var version = "1.0.0"
        var description: String?
        var author: String?
        var matches: [String] = []
        var includes: [String] = []
        var excludes: [String] = []
        var excludeMatches: [String] = []
        var runAt: ExtensionRunAt = .documentEnd
        var grants: [String] = []
        var connects: [String] = []
        var requires: [UserScriptRequire] = []
        var resources: [UserScriptResource] = []
        var noFrames = false
        var homepageURL: String?
        var downloadURL: String?
        var updateURL: String?
        var iconURL: String?

        let metaLines = lines[(startIdx + 1)..<endIdx]
        for rawLine in metaLines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("//") else { continue }
            let body = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
            guard body.hasPrefix("@") else { continue }

            let parts = body.split(maxSplits: 1, omittingEmptySubsequences: true) { $0.isWhitespace }
            guard let directive = parts.first else { continue }
            let key = String(directive.dropFirst()).lowercased()
            let value = parts.count > 1
                ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                : ""

            switch key {
            case "name":
                if name == nil && !value.isEmpty { name = value }
            case "namespace":
                if namespace == nil && !value.isEmpty { namespace = value }
            case "version":
                if !value.isEmpty { version = value }
            case "description":
                if description == nil && !value.isEmpty { description = value }
            case "author":
                if author == nil && !value.isEmpty { author = value }
            case "match":
                if !value.isEmpty { matches.append(value) }
            case "include":
                if !value.isEmpty { includes.append(value) }
            case "exclude":
                if !value.isEmpty { excludes.append(value) }
            case "exclude-match":
                if !value.isEmpty { excludeMatches.append(value) }
            case "run-at":
                runAt = ExtensionRunAt(parsing: value)
            case "grant":
                if !value.isEmpty { grants.append(value) }
            case "connect":
                if !value.isEmpty { connects.append(value) }
            case "require":
                if !value.isEmpty {
                    let (cleanURL, sha256) = splitSRI(value)
                    requires.append(UserScriptRequire(url: cleanURL, sha256Hex: sha256))
                }
            case "resource":
                let resParts = value.split(maxSplits: 1, omittingEmptySubsequences: true) { $0.isWhitespace }
                if resParts.count == 2 {
                    let resName = String(resParts[0])
                    let (cleanURL, sha256) = splitSRI(String(resParts[1]))
                    resources.append(UserScriptResource(name: resName, url: cleanURL, sha256Hex: sha256))
                }
            case "noframes":
                noFrames = true
            case "homepage", "homepageurl":
                if !value.isEmpty { homepageURL = value }
            case "downloadurl":
                if !value.isEmpty { downloadURL = value }
            case "updateurl":
                if !value.isEmpty { updateURL = value }
            case "icon", "iconurl", "icon64", "icon64url":
                if iconURL == nil && !value.isEmpty { iconURL = value }
            default:
                break
            }
        }

        let resolvedName = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedName.isEmpty else {
            throw ExtensionEngineError.invalidUserScript("UserScript metadata must specify @name.")
        }

        return UserScriptMetadata(
            name: resolvedName,
            namespace: namespace,
            version: version,
            description: description,
            author: author,
            matches: matches,
            includes: includes,
            excludes: excludes,
            excludeMatches: excludeMatches,
            runAt: runAt,
            grants: grants,
            connects: connects,
            requires: requires,
            resources: resources,
            noFrames: noFrames,
            homepageURL: homepageURL,
            downloadURL: downloadURL,
            updateURL: updateURL,
            iconURL: iconURL,
            scriptFileName: defaultFileName
        )
    }

    private static func splitSRI(_ rawURL: String) -> (url: String, sha256Hex: String?) {
        guard let hashRange = rawURL.range(of: "#sha256=", options: .caseInsensitive) else {
            return (rawURL, nil)
        }
        let baseURL = String(rawURL[..<hashRange.lowerBound])
        let digestPart = String(rawURL[hashRange.upperBound...])
            .split(separator: ",", maxSplits: 1)
            .first
            .map(String.init)
        return (baseURL, digestPart?.lowercased())
    }
}
