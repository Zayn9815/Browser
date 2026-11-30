import Foundation
import PrismCore

/// Validates MV3 `manifest.json` with exact line/column JSON syntax diagnostics,
/// schema validation, on-disk asset checks, match pattern validation, and iOS WebKit hints.
public actor ManifestValidator {
    public static let shared = ManifestValidator()

    private struct SourceLocation: Sendable, Equatable {
        let line: Int
        let column: Int
    }

    private struct JSONSyntaxParseResult {
        let keyLocations: [String: SourceLocation]
        let syntaxError: ManifestValidationIssue?
    }

    public init() {}

    public func validate(manifestURL: URL) -> ManifestValidationReport {
        let dir = manifestURL.deletingLastPathComponent()
        guard let data = try? Data(contentsOf: manifestURL),
              let rawString = String(data: data, encoding: .utf8) else {
            return ManifestValidationReport(
                issues: [
                    ManifestValidationIssue(
                        severity: .error,
                        line: 1,
                        column: 1,
                        keyPath: nil,
                        message: "Unable to read manifest.json as UTF-8 text.",
                        remediation: "Ensure manifest.json exists in the extension root folder and is UTF-8 encoded."
                    )
                ],
                parsedManifest: nil
            )
        }
        return validate(jsonString: rawString, extensionDirectory: dir)
    }

    public func validate(jsonString: String, extensionDirectory: URL? = nil) -> ManifestValidationReport {
        var issues: [ManifestValidationIssue] = []

        // 1. Line/Column JSON syntax parse + key location index
        let syntaxResult = JSONLocationScanner.scan(jsonString)
        if let syntaxError = syntaxResult.syntaxError {
            return ManifestValidationReport(issues: [syntaxError], parsedManifest: nil)
        }

        guard let data = jsonString.data(using: .utf8) else {
            return ManifestValidationReport(
                issues: [
                    ManifestValidationIssue(
                        severity: .error,
                        line: 1,
                        column: 1,
                        message: "manifest.json could not be encoded as UTF-8."
                    )
                ],
                parsedManifest: nil
            )
        }

        let rawObject: Any
        do {
            rawObject = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            return ManifestValidationReport(
                issues: [
                    ManifestValidationIssue(
                        severity: .error,
                        line: 1,
                        column: 1,
                        message: "Invalid JSON: \(error.localizedDescription)"
                    )
                ],
                parsedManifest: nil
            )
        }

        guard let dict = rawObject as? [String: Any] else {
            return ManifestValidationReport(
                issues: [
                    ManifestValidationIssue(
                        severity: .error,
                        line: 1,
                        column: 1,
                        message: "Top-level manifest.json value must be a JSON object `{ ... }`."
                    )
                ],
                parsedManifest: nil
            )
        }

        let locs = syntaxResult.keyLocations

        // 2. MV3 Required Fields & Schema Checks
        if let mv = dict["manifest_version"] as? Int {
            if mv != 3 {
                let loc = locs["manifest_version"]
                issues.append(ManifestValidationIssue(
                    severity: .error,
                    line: loc?.line,
                    column: loc?.column,
                    keyPath: "manifest_version",
                    message: "Unsupported manifest_version \(mv). PrismDM requires Manifest V3 (`3`).",
                    remediation: "Update `\"manifest_version\": 3` and migrate MV2 APIs."
                ))
            }
        } else if dict["manifest_version"] != nil {
            let loc = locs["manifest_version"]
            issues.append(ManifestValidationIssue(
                severity: .error,
                line: loc?.line,
                column: loc?.column,
                keyPath: "manifest_version",
                message: "`manifest_version` must be an integer (`3`)."
            ))
        } else {
            issues.append(ManifestValidationIssue(
                severity: .error,
                line: 1,
                column: 1,
                keyPath: "manifest_version",
                message: "Missing required key `manifest_version`.",
                remediation: "Add `\"manifest_version\": 3`."
            ))
        }

        if let name = dict["name"] as? String {
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let loc = locs["name"]
                issues.append(ManifestValidationIssue(
                    severity: .error,
                    line: loc?.line,
                    column: loc?.column,
                    keyPath: "name",
                    message: "`name` cannot be empty."
                ))
            }
        } else {
            let loc = locs["name"]
            issues.append(ManifestValidationIssue(
                severity: .error,
                line: loc?.line ?? 1,
                column: loc?.column ?? 1,
                keyPath: "name",
                message: "Missing or non-string required key `name`."
            ))
        }

        if let version = dict["version"] as? String {
            let versionRegex = #"^\d+(?:\.\d+){0,3}$"#
            if version.range(of: versionRegex, options: .regularExpression) == nil {
                let loc = locs["version"]
                issues.append(ManifestValidationIssue(
                    severity: .warning,
                    line: loc?.line,
                    column: loc?.column,
                    keyPath: "version",
                    message: "`version` (`\(version)`) should use 1–4 dot-separated integers (e.g., `1.0.0`)."
                ))
            }
        } else {
            let loc = locs["version"]
            issues.append(ManifestValidationIssue(
                severity: .error,
                line: loc?.line ?? 1,
                column: loc?.column ?? 1,
                keyPath: "version",
                message: "Missing or non-string required key `version`."
            ))
        }

        // 3. Content Scripts, Match Patterns, & Disk Existence
        if let rawScripts = dict["content_scripts"] {
            if let scripts = rawScripts as? [[String: Any]] {
                for (index, script) in scripts.enumerated() {
                    let basePath = "content_scripts[\(index)]"
                    let matches = script["matches"] as? [String] ?? []
                    if matches.isEmpty {
                        let loc = locs["\(basePath).matches"] ?? locs["content_scripts"]
                        issues.append(ManifestValidationIssue(
                            severity: .error,
                            line: loc?.line,
                            column: loc?.column,
                            keyPath: "\(basePath).matches",
                            message: "`\(basePath).matches` must be a non-empty array of match patterns."
                        ))
                    } else {
                        for (mIndex, pattern) in matches.enumerated() {
                            if let patternError = Self.validateMatchPattern(pattern) {
                                let loc = locs["\(basePath).matches[\(mIndex)]"] ?? locs["\(basePath).matches"]
                                issues.append(ManifestValidationIssue(
                                    severity: .error,
                                    line: loc?.line,
                                    column: loc?.column,
                                    keyPath: "\(basePath).matches[\(mIndex)]",
                                    message: "Invalid match pattern `\(pattern)`: \(patternError)",
                                    remediation: "Use `<all_urls>` or `<scheme>://<host>/<path>` (e.g., `https://*.example.com/*`)."
                                ))
                            }
                        }
                    }

                    if let excludeMatches = script["exclude_matches"] as? [String] {
                        for (eIndex, pattern) in excludeMatches.enumerated() {
                            if let patternError = Self.validateMatchPattern(pattern) {
                                let loc = locs["\(basePath).exclude_matches[\(eIndex)]"] ?? locs["\(basePath).exclude_matches"]
                                issues.append(ManifestValidationIssue(
                                    severity: .error,
                                    line: loc?.line,
                                    column: loc?.column,
                                    keyPath: "\(basePath).exclude_matches[\(eIndex)]",
                                    message: "Invalid exclude_matches pattern `\(pattern)`: \(patternError)"
                                ))
                            }
                        }
                    }

                    if let runAt = script["run_at"] as? String {
                        let validRunAt: Set<String> = ["document_start", "document_end", "document_idle"]
                        if !validRunAt.contains(runAt) {
                            let loc = locs["\(basePath).run_at"] ?? locs["content_scripts"]
                            issues.append(ManifestValidationIssue(
                                severity: .error,
                                line: loc?.line,
                                column: loc?.column,
                                keyPath: "\(basePath).run_at",
                                message: "Invalid `run_at` value `\(runAt)`. Expected `document_start`, `document_end`, or `document_idle`."
                            ))
                        }
                    }

                    let jsFiles = script["js"] as? [String] ?? []
                    let cssFiles = script["css"] as? [String] ?? []
                    if jsFiles.isEmpty && cssFiles.isEmpty {
                        let loc = locs[basePath] ?? locs["content_scripts"]
                        issues.append(ManifestValidationIssue(
                            severity: .warning,
                            line: loc?.line,
                            column: loc?.column,
                            keyPath: basePath,
                            message: "`\(basePath)` defines neither `js` nor `css` files."
                        ))
                    }

                    if let dir = extensionDirectory {
                        for (jIdx, file) in jsFiles.enumerated() {
                            if !Self.assetExists(relativePath: file, in: dir) {
                                let loc = locs["\(basePath).js[\(jIdx)]"] ?? locs["\(basePath).js"]
                                issues.append(ManifestValidationIssue(
                                    severity: .error,
                                    line: loc?.line,
                                    column: loc?.column,
                                    keyPath: "\(basePath).js[\(jIdx)]",
                                    message: "Referenced JS file not found on disk: `\(file)`."
                                ))
                            }
                        }
                        for (cIdx, file) in cssFiles.enumerated() {
                            if !Self.assetExists(relativePath: file, in: dir) {
                                let loc = locs["\(basePath).css[\(cIdx)]"] ?? locs["\(basePath).css"]
                                issues.append(ManifestValidationIssue(
                                    severity: .error,
                                    line: loc?.line,
                                    column: loc?.column,
                                    keyPath: "\(basePath).css[\(cIdx)]",
                                    message: "Referenced CSS file not found on disk: `\(file)`."
                                ))
                            }
                        }
                    }
                }
            } else {
                let loc = locs["content_scripts"]
                issues.append(ManifestValidationIssue(
                    severity: .error,
                    line: loc?.line,
                    column: loc?.column,
                    keyPath: "content_scripts",
                    message: "`content_scripts` must be an array of content script objects."
                ))
            }
        }

        // 4. Host Permissions & Permissions + iOS WebKit Hints
        if let hostPermissions = dict["host_permissions"] as? [String] {
            for (index, pattern) in hostPermissions.enumerated() {
                if let patternError = Self.validateMatchPattern(pattern) {
                    let loc = locs["host_permissions[\(index)]"] ?? locs["host_permissions"]
                    issues.append(ManifestValidationIssue(
                        severity: .error,
                        line: loc?.line,
                        column: loc?.column,
                        keyPath: "host_permissions[\(index)]",
                        message: "Invalid host_permission `\(pattern)`: \(patternError)"
                    ))
                }
            }
        }

        let unsupportedIOSPermissions: [String: (ManifestIssueSeverity, String)] = [
            "webRequestBlocking": (.warning, "`webRequestBlocking` is not supported in iOS WKWebView; use `declarativeNetRequest` instead."),
            "debugger": (.hint, "`debugger` API is unavailable on iOS WKWebView; use PrismDM DevTools Drawer instead."),
            "tabCapture": (.hint, "`tabCapture` is unsupported in iOS WKWebView."),
            "offscreen": (.hint, "`offscreen` documents are not supported on iOS; use content scripts or background shim."),
            "nativeMessaging": (.warning, "`nativeMessaging` is unavailable inside the iOS sandbox."),
        ]

        if let permissions = dict["permissions"] as? [String] {
            for (index, perm) in permissions.enumerated() {
                if let (severity, msg) = unsupportedIOSPermissions[perm] {
                    let loc = locs["permissions[\(index)]"] ?? locs["permissions"]
                    issues.append(ManifestValidationIssue(
                        severity: severity,
                        line: loc?.line,
                        column: loc?.column,
                        keyPath: "permissions[\(index)]",
                        message: msg
                    ))
                }
            }
        }

        // 5. Background Service Worker (Disk + iOS WebKit Hint)
        if let bg = dict["background"] as? [String: Any] {
            if let sw = bg["service_worker"] as? String {
                if let dir = extensionDirectory, !Self.assetExists(relativePath: sw, in: dir) {
                    let loc = locs["background.service_worker"] ?? locs["background"]
                    issues.append(ManifestValidationIssue(
                        severity: .error,
                        line: loc?.line,
                        column: loc?.column,
                        keyPath: "background.service_worker",
                        message: "Background service_worker file not found on disk: `\(sw)`."
                    ))
                }
                let loc = locs["background.service_worker"] ?? locs["background"]
                issues.append(ManifestValidationIssue(
                    severity: .hint,
                    line: loc?.line,
                    column: loc?.column,
                    keyPath: "background.service_worker",
                    message: "iOS WebKit executes `background.service_worker` as a lightweight non-persistent shim rather than a persistent Service Worker.",
                    remediation: "Keep state in `chrome.storage.local` and avoid long-lived in-memory timers."
                ))
            }
            if bg["scripts"] != nil && bg["service_worker"] == nil {
                let loc = locs["background.scripts"] ?? locs["background"]
                issues.append(ManifestValidationIssue(
                    severity: .warning,
                    line: loc?.line,
                    column: loc?.column,
                    keyPath: "background.scripts",
                    message: "MV3 prefers `background.service_worker` over MV2 `background.scripts`."
                ))
            }
        }

        // 6. Declarative Net Request Disk Checks
        if let dnr = dict["declarative_net_request"] as? [String: Any],
           let resources = dnr["rule_resources"] as? [[String: Any]],
           let dir = extensionDirectory {
            for (index, res) in resources.enumerated() {
                if let path = res["path"] as? String, !Self.assetExists(relativePath: path, in: dir) {
                    let loc = locs["declarative_net_request.rule_resources[\(index)].path"] ?? locs["declarative_net_request"]
                    issues.append(ManifestValidationIssue(
                        severity: .error,
                        line: loc?.line,
                        column: loc?.column,
                        keyPath: "declarative_net_request.rule_resources[\(index)].path",
                        message: "DNR rule_resources file not found on disk: `\(path)`."
                    ))
                }
            }
        }

        // 7. Action Popup & Icons Disk Checks
        if let dir = extensionDirectory {
            if let action = dict["action"] as? [String: Any],
               let popup = action["default_popup"] as? String,
               !Self.assetExists(relativePath: popup, in: dir) {
                let loc = locs["action.default_popup"] ?? locs["action"]
                issues.append(ManifestValidationIssue(
                    severity: .error,
                    line: loc?.line,
                    column: loc?.column,
                    keyPath: "action.default_popup",
                    message: "Popup HTML file not found on disk: `\(popup)`."
                ))
            }
            if let icons = dict["icons"] as? [String: String] {
                for (sizeKey, iconPath) in icons {
                    if !Self.assetExists(relativePath: iconPath, in: dir) {
                        let loc = locs["icons.\(sizeKey)"] ?? locs["icons"]
                        issues.append(ManifestValidationIssue(
                            severity: .warning,
                            line: loc?.line,
                            column: loc?.column,
                            keyPath: "icons.\(sizeKey)",
                            message: "Icon file not found on disk: `\(iconPath)`."
                        ))
                    }
                }
            }
        }

        let decodedManifest = try? JSONDecoder().decode(UnpackedExtensionManifest.self, from: data)
        return ManifestValidationReport(issues: issues, parsedManifest: decodedManifest)
    }

    // MARK: - Match Pattern Validator

    public nonisolated static func validateMatchPattern(_ pattern: String) -> String? {
        if pattern == "<all_urls>" {
            return nil
        }
        guard let schemeRange = pattern.range(of: "://") else {
            return "Missing `://` separator."
        }
        let scheme = String(pattern[..<schemeRange.lowerBound])
        let validSchemes: Set<String> = ["http", "https", "*", "file"]
        guard validSchemes.contains(scheme) else {
            return "Unsupported scheme `\(scheme)`. Use `http`, `https`, `*`, or `file`."
        }

        let rest = String(pattern[schemeRange.upperBound...])
        if scheme == "file" {
            guard rest.hasPrefix("/") else {
                return "`file://` patterns must start with `/`."
            }
            return nil
        }

        guard let slashIndex = rest.firstIndex(of: "/") else {
            return "Missing path component (must include at least `/`, e.g., `/*`)."
        }
        let host = String(rest[..<slashIndex])
        if host.isEmpty {
            return "Host cannot be empty for `\(scheme)://`."
        }
        if host != "*" && host.contains("*") {
            if !host.hasPrefix("*.") || host.dropFirst(2).contains("*") {
                return "Wildcard `*` in host is only valid as `*` or `*.domain`."
            }
        }
        return nil
    }

    private nonisolated static func assetExists(relativePath: String, in directory: URL) -> Bool {
        let trimmed = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty, !trimmed.contains("..") else { return false }
        let target = directory.appendingPathComponent(trimmed)
        return FileManager.default.fileExists(atPath: target.path)
    }

    // MARK: - Lightweight Line/Column JSON Scanner

    private enum JSONLocationScanner {
        static func scan(_ source: String) -> JSONSyntaxParseResult {
            var scanner = ScannerState(source)
            let locations = scanner.parseRoot()
            return JSONSyntaxParseResult(keyLocations: locations, syntaxError: scanner.error)
        }

        private struct ScannerState {
            let scalars: [UnicodeScalar]
            var index: Int = 0
            var line: Int = 1
            var column: Int = 1
            var keyLocations: [String: SourceLocation] = [:]
            var error: ManifestValidationIssue?

            init(_ text: String) {
                self.scalars = Array(text.unicodeScalars)
            }

            mutating func parseRoot() -> [String: SourceLocation] {
                skipWhitespace()
                guard index < scalars.count else {
                    recordError("manifest.json is empty.")
                    return [:]
                }
                parseValue(path: "")
                if error == nil {
                    skipWhitespace()
                    if index < scalars.count {
                        recordError("Unexpected trailing character `\(scalars[index])` after JSON root.")
                    }
                }
                return keyLocations
            }

            private mutating func parseValue(path: String) {
                guard error == nil else { return }
                skipWhitespace()
                guard index < scalars.count else {
                    recordError("Unexpected end of JSON input.")
                    return
                }
                switch scalars[index] {
                case "{":
                    parseObject(path: path)
                case "[":
                    parseArray(path: path)
                case "\"":
                    _ = parseString()
                case "t":
                    expectLiteral("true")
                case "f":
                    expectLiteral("false")
                case "n":
                    expectLiteral("null")
                case "-", "0"..."9":
                    parseNumber()
                default:
                    recordError("Unexpected token `\(scalars[index])`.")
                }
            }

            private mutating func parseObject(path: String) {
                advance() // '{'
                skipWhitespace()
                if peek() == "}" {
                    advance()
                    return
                }
                while error == nil {
                    skipWhitespace()
                    guard peek() == "\"" else {
                        recordError("Expected string property key in JSON object.")
                        return
                    }
                    let keyLoc = SourceLocation(line: line, column: column)
                    guard let key = parseString() else { return }
                    let childPath = path.isEmpty ? key : "\(path).\(key)"
                    keyLocations[childPath] = keyLoc

                    skipWhitespace()
                    guard peek() == ":" else {
                        recordError("Expected `:` after key `\(key)`.")
                        return
                    }
                    advance()
                    parseValue(path: childPath)
                    guard error == nil else { return }

                    skipWhitespace()
                    if peek() == "," {
                        advance()
                        skipWhitespace()
                        if peek() == "}" {
                            recordError("Trailing comma before `}` is not allowed in JSON.")
                            return
                        }
                    } else if peek() == "}" {
                        advance()
                        return
                    } else {
                        recordError("Expected `,` or `}` in JSON object.")
                        return
                    }
                }
            }

            private mutating func parseArray(path: String) {
                advance() // '['
                skipWhitespace()
                if peek() == "]" {
                    advance()
                    return
                }
                var idx = 0
                while error == nil {
                    let elemLoc = SourceLocation(line: line, column: column)
                    let elemPath = "\(path)[\(idx)]"
                    keyLocations[elemPath] = elemLoc
                    parseValue(path: elemPath)
                    guard error == nil else { return }

                    skipWhitespace()
                    if peek() == "," {
                        advance()
                        skipWhitespace()
                        if peek() == "]" {
                            recordError("Trailing comma before `]` is not allowed in JSON.")
                            return
                        }
                        idx += 1
                    } else if peek() == "]" {
                        advance()
                        return
                    } else {
                        recordError("Expected `,` or `]` in JSON array.")
                        return
                    }
                }
            }

            private mutating func parseString() -> String? {
                advance() // '"'
                var result = ""
                while index < scalars.count {
                    let ch = scalars[index]
                    if ch == "\"" {
                        advance()
                        return result
                    }
                    if ch == "\\" {
                        advance()
                        guard index < scalars.count else {
                            recordError("Unterminated escape sequence in string.")
                            return nil
                        }
                        let esc = scalars[index]
                        switch esc {
                        case "\"", "\\", "/":
                            result.unicodeScalars.append(esc)
                            advance()
                        case "b": result.append("\u{08}"); advance()
                        case "f": result.append("\u{0C}"); advance()
                        case "n": result.append("\n"); advance()
                        case "r": result.append("\r"); advance()
                        case "t": result.append("\t"); advance()
                        case "u":
                            advance()
                            var hex = ""
                            for _ in 0..<4 {
                                guard index < scalars.count else {
                                    recordError("Incomplete Unicode escape in string.")
                                    return nil
                                }
                                hex.unicodeScalars.append(scalars[index])
                                advance()
                            }
                            if let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) {
                                result.unicodeScalars.append(scalar)
                            } else {
                                recordError("Invalid Unicode escape `\\u\(hex)`.")
                                return nil
                            }
                        default:
                            recordError("Invalid escape sequence `\\\(esc)`.")
                            return nil
                        }
                    } else if ch.value < 0x20 {
                        recordError("Unescaped control character in JSON string.")
                        return nil
                    } else {
                        result.unicodeScalars.append(ch)
                        advance()
                    }
                }
                recordError("Unterminated JSON string literal.")
                return nil
            }

            private mutating func parseNumber() {
                if peek() == "-" { advance() }
                guard let first = peek(), first >= "0", first <= "9" else {
                    recordError("Invalid JSON number.")
                    return
                }
                if first == "0" {
                    advance()
                } else {
                    while let d = peek(), d >= "0", d <= "9" { advance() }
                }
                if peek() == "." {
                    advance()
                    guard let d = peek(), d >= "0", d <= "9" else {
                        recordError("Invalid fractional JSON number.")
                        return
                    }
                    while let d = peek(), d >= "0", d <= "9" { advance() }
                }
                if peek() == "e" || peek() == "E" {
                    advance()
                    if peek() == "+" || peek() == "-" { advance() }
                    guard let d = peek(), d >= "0", d <= "9" else {
                        recordError("Invalid exponent in JSON number.")
                        return
                    }
                    while let d = peek(), d >= "0", d <= "9" { advance() }
                }
            }

            private mutating func expectLiteral(_ literal: String) {
                for expected in literal.unicodeScalars {
                    guard peek() == expected else {
                        recordError("Invalid token; expected `\(literal)`.")
                        return
                    }
                    advance()
                }
            }

            private mutating func skipWhitespace() {
                while index < scalars.count {
                    let ch = scalars[index]
                    if ch == " " || ch == "\t" || ch == "\r" || ch == "\n" {
                        advance()
                    } else {
                        break
                    }
                }
            }

            private func peek() -> UnicodeScalar? {
                index < scalars.count ? scalars[index] : nil
            }

            private mutating func advance() {
                guard index < scalars.count else { return }
                if scalars[index] == "\n" {
                    line += 1
                    column = 1
                } else {
                    column += 1
                }
                index += 1
            }

            private mutating func recordError(_ message: String) {
                if error == nil {
                    error = ManifestValidationIssue(
                        severity: .error,
                        line: line,
                        column: column,
                        keyPath: nil,
                        message: message,
                        remediation: "Fix the JSON syntax error at line \(line), column \(column)."
                    )
                }
            }
        }
    }
}
