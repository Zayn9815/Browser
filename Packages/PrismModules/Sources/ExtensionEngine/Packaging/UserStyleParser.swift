import Foundation

public enum UserStyleParser: Sendable {
    public static func parse(source: String, defaultFileName: String = "style.user.css") throws -> UserStyleMetadata {
        var name: String?
        var namespace: String?
        var version = "1.0.0"
        var description: String?
        var author: String?
        var homepageURL: String?
        var preprocessor: String?

        if let startRange = source.range(of: "==UserStyle=="),
           let endRange = source.range(of: "==/UserStyle==", range: startRange.upperBound..<source.endIndex) {
            let block = String(source[startRange.upperBound..<endRange.lowerBound])
            for rawLine in block.components(separatedBy: .newlines) {
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("@") else { continue }
                let parts = trimmed.split(maxSplits: 1, omittingEmptySubsequences: true) { $0.isWhitespace }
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
                case "homepageurl":
                    if !value.isEmpty { homepageURL = value }
                case "preprocessor":
                    if !value.isEmpty { preprocessor = value }
                default:
                    break
                }
            }
        }

        let sections = extractSections(from: source)
        let resolvedName = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedName.isEmpty || !sections.isEmpty else {
            throw ExtensionEngineError.invalidUserStyle("Missing ==UserStyle== header and CSS rules.")
        }

        return UserStyleMetadata(
            name: resolvedName.isEmpty ? "UserStyle" : resolvedName,
            namespace: namespace,
            version: version,
            description: description,
            author: author,
            homepageURL: homepageURL,
            preprocessor: preprocessor,
            sections: sections,
            styleFileName: defaultFileName
        )
    }

    private static func extractSections(from source: String) -> [UserStyleSection] {
        var sections: [UserStyleSection] = []
        let pattern = #"@(?:-moz-)?document\s+([^{]+)\{"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return sections
        }

        let nsSource = source as NSString
        let matches = regex.matches(in: source, range: NSRange(location: 0, length: nsSource.length))
        if matches.isEmpty {
            let stripped = stripMetadataComment(source).trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty {
                sections.append(UserStyleSection(css: stripped))
            }
            return sections
        }

        for match in matches {
            guard match.numberOfRanges >= 2 else { continue }
            let ruleHeader = nsSource.substring(with: match.range(at: 1))
            let bodyStart = match.range.location + match.range.length
            guard let bodyEnd = findMatchingBrace(in: source, startingAfterOpenBraceAtUTF16: bodyStart) else {
                continue
            }
            let cssBody = nsSource.substring(with: NSRange(location: bodyStart, length: bodyEnd - bodyStart))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cssBody.isEmpty else { continue }

            let (urls, prefixes, domains, regexps) = parseDocumentConditions(ruleHeader)
            sections.append(
                UserStyleSection(
                    urls: urls,
                    urlPrefixes: prefixes,
                    domains: domains,
                    regexps: regexps,
                    css: cssBody
                )
            )
        }
        return sections
    }

    private static func stripMetadataComment(_ source: String) -> String {
        guard let start = source.range(of: "/*"),
              let userStyle = source.range(of: "==UserStyle==", range: start.upperBound..<source.endIndex),
              let end = source.range(of: "*/", range: userStyle.upperBound..<source.endIndex)
        else {
            return source
        }
        var copy = source
        copy.removeSubrange(start.lowerBound..<end.upperBound)
        return copy
    }

    private static func findMatchingBrace(in source: String, startingAfterOpenBraceAtUTF16 startOffset: Int) -> Int? {
        let utf16 = Array(source.utf16)
        var depth = 1
        var index = startOffset
        var inSingleQuote = false
        var inDoubleQuote = false
        var escaped = false

        while index < utf16.count {
            let codeUnit = utf16[index]
            if escaped {
                escaped = false
                index += 1
                continue
            }
            if codeUnit == 0x5C { // '\'
                escaped = true
                index += 1
                continue
            }
            if codeUnit == 0x27 && !inDoubleQuote { // '\''
                inSingleQuote.toggle()
            } else if codeUnit == 0x22 && !inSingleQuote { // '"'
                inDoubleQuote.toggle()
            } else if !inSingleQuote && !inDoubleQuote {
                if codeUnit == 0x7B { // '{'
                    depth += 1
                } else if codeUnit == 0x7D { // '}'
                    depth -= 1
                    if depth == 0 {
                        return index
                    }
                }
            }
            index += 1
        }
        return nil
    }

    private static func parseDocumentConditions(_ header: String) -> (
        urls: [String],
        prefixes: [String],
        domains: [String],
        regexps: [String]
    ) {
        var urls: [String] = []
        var prefixes: [String] = []
        var domains: [String] = []
        var regexps: [String] = []

        let fnPattern = #"(url|url-prefix|domain|regexp)\(\s*(?:"([^"]*)"|'([^']*)'|([^)\s]+))\s*\)"#
        guard let regex = try? NSRegularExpression(pattern: fnPattern, options: [.caseInsensitive]) else {
            return (urls, prefixes, domains, regexps)
        }
        let nsHeader = header as NSString
        for match in regex.matches(in: header, range: NSRange(location: 0, length: nsHeader.length)) {
            let fnName = nsHeader.substring(with: match.range(at: 1)).lowercased()
            var arg = ""
            for idx in 2...4 where match.range(at: idx).location != NSNotFound {
                arg = nsHeader.substring(with: match.range(at: idx))
                break
            }
            guard !arg.isEmpty else { continue }
            switch fnName {
            case "url":
                urls.append(arg)
            case "url-prefix":
                prefixes.append(arg)
            case "domain":
                domains.append(arg)
            case "regexp":
                regexps.append(arg)
            default:
                break
            }
        }
        return (urls, prefixes, domains, regexps)
    }
}
