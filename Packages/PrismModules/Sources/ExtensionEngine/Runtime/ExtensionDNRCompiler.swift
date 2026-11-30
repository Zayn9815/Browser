import Foundation
import WebKit

public struct DNRRule: Sendable, Codable, Equatable {
    public struct Action: Sendable, Codable, Equatable {
        public var type: String
        public init(type: String) {
            self.type = type
        }
    }

    public struct Condition: Sendable, Codable, Equatable {
        public var urlFilter: String?
        public var regexFilter: String?
        public var isUrlFilterCaseSensitive: Bool?
        public var initiatorDomains: [String]?
        public var excludedInitiatorDomains: [String]?
        public var requestDomains: [String]?
        public var excludedRequestDomains: [String]?
        public var resourceTypes: [String]?
        public var excludedResourceTypes: [String]?
        public var domainType: String?
    }

    public var id: Int
    public var priority: Int?
    public var action: Action
    public var condition: Condition
}

public struct WebKitContentRule: Sendable, Encodable, Equatable {
    public struct Trigger: Sendable, Encodable, Equatable {
        public var urlFilter: String
        public var urlFilterIsCaseSensitive: Bool?
        public var ifDomain: [String]?
        public var unlessDomain: [String]?
        public var resourceType: [String]?
        public var loadType: [String]?

        enum CodingKeys: String, CodingKey {
            case urlFilter = "url-filter"
            case urlFilterIsCaseSensitive = "url-filter-is-case-sensitive"
            case ifDomain = "if-domain"
            case unlessDomain = "unless-domain"
            case resourceType = "resource-type"
            case loadType = "load-type"
        }
    }

    public struct Action: Sendable, Encodable, Equatable {
        public var type: String
        public init(type: String) {
            self.type = type
        }
    }

    public var trigger: Trigger
    public var action: Action
}

public enum ExtensionDNRCompiler {
    public static let maxWebKitRules = 150_000

    public static func ruleListIdentifier(for extensionID: String) -> String {
        "prism.ext.dnr.\(extensionID)"
    }

    public static func compileJSONRules(from dnrRulesData: Data) throws -> (jsonString: String, ruleCount: Int) {
        let decoder = JSONDecoder()
        let rules: [DNRRule]
        do {
            rules = try decoder.decode([DNRRule].self, from: dnrRulesData)
        } catch {
            throw ExtensionEngineError.dnrCompilationFailed(error.localizedDescription)
        }

        let converted = convert(rules: rules)
        guard converted.count <= maxWebKitRules else {
            throw ExtensionEngineError.dnrCompilationFailed(
                "Converted DNR rule count (\(converted.count)) exceeds WebKit's \(maxWebKitRules) rule ceiling."
            )
        }

        let encoder = JSONEncoder()
        let encoded = try encoder.encode(converted)
        guard let jsonString = String(data: encoded, encoding: .utf8),
              jsonString.utf8.allSatisfy({ $0 < 0x80 })
        else {
            throw ExtensionEngineError.dnrCompilationFailed("Compiled WebKit rule list contains non-ASCII characters.")
        }
        return (jsonString, converted.count)
    }

    public static func convert(rules: [DNRRule]) -> [WebKitContentRule] {
        var output: [WebKitContentRule] = []
        output.reserveCapacity(rules.count)

        let sorted = rules.sorted { ($0.priority ?? 1) > ($1.priority ?? 1) }
        for rule in sorted {
            guard let wkAction = mapAction(rule.action.type) else { continue }
            guard let urlFilter = buildASCIIURLFilter(from: rule.condition) else { continue }

            var ifDomains = rule.condition.initiatorDomains?.compactMap(sanitizeDomain)
            if ifDomains?.isEmpty == true { ifDomains = nil }

            var unlessDomains = rule.condition.excludedInitiatorDomains?.compactMap(sanitizeDomain)
            if unlessDomains?.isEmpty == true { unlessDomains = nil }

            // WebKit forbids setting both if-domain and unless-domain on the same rule
            if ifDomains != nil && unlessDomains != nil {
                unlessDomains = nil
            }

            let resourceTypes = mapResourceTypes(rule.condition.resourceTypes)
            let loadTypes = mapLoadTypes(rule.condition.domainType)

            let trigger = WebKitContentRule.Trigger(
                urlFilter: urlFilter,
                urlFilterIsCaseSensitive: rule.condition.isUrlFilterCaseSensitive,
                ifDomain: ifDomains,
                unlessDomain: unlessDomains,
                resourceType: resourceTypes,
                loadType: loadTypes
            )
            output.append(WebKitContentRule(trigger: trigger, action: wkAction))
        }
        return output
    }

    @MainActor
    public static func compileAndCache(
        extensionID: String,
        manifest: ExtensionManifest,
        extensionRootURL: URL
    ) async throws -> (ruleList: WKContentRuleList?, ruleCount: Int) {
        guard let resources = manifest.declarativeNetRequest?.ruleResources else {
            return (nil, 0)
        }
        let enabledResources = resources.filter(\.enabled)
        guard !enabledResources.isEmpty else {
            return (nil, 0)
        }

        var allRules: [DNRRule] = []
        let decoder = JSONDecoder()
        for res in enabledResources {
            let cleanPath = res.path.hasPrefix("/") ? String(res.path.dropFirst()) : res.path
            let fileURL = extensionRootURL.appendingPathComponent(cleanPath)
            guard FileManager.default.fileExists(atPath: fileURL.path) else { continue }
            let data = try Data(contentsOf: fileURL)
            if let parsed = try? decoder.decode([DNRRule].self, from: data) {
                allRules.append(contentsOf: parsed)
            }
        }

        let converted = convert(rules: allRules)
        guard !converted.isEmpty else {
            return (nil, 0)
        }
        guard converted.count <= maxWebKitRules else {
            throw ExtensionEngineError.dnrCompilationFailed(
                "Converted DNR rule count (\(converted.count)) exceeds \(maxWebKitRules)."
            )
        }

        let encoded = try JSONEncoder().encode(converted)
        guard let jsonString = String(data: encoded, encoding: .utf8),
              jsonString.utf8.allSatisfy({ $0 < 0x80 })
        else {
            throw ExtensionEngineError.dnrCompilationFailed("Non-ASCII content in compiled DNR rules.")
        }

        guard let store = WKContentRuleListStore.default() else {
            throw ExtensionEngineError.dnrCompilationFailed("WKContentRuleListStore is unavailable.")
        }

        let identifier = ruleListIdentifier(for: extensionID)
        let ruleList = try await store.compileContentRuleList(
            forIdentifier: identifier,
            encodedContentRuleList: jsonString
        )
        return (ruleList, converted.count)
    }

    @MainActor
    public static func removeCachedRuleList(for extensionID: String) async {
        guard let store = WKContentRuleListStore.default() else { return }
        try? await store.removeContentRuleList(forIdentifier: ruleListIdentifier(for: extensionID))
    }

    // MARK: - Helpers

    private static func mapAction(_ dnrType: String) -> WebKitContentRule.Action? {
        switch dnrType.lowercased() {
        case "block":
            return WebKitContentRule.Action(type: "block")
        case "allow", "allowallrequests":
            return WebKitContentRule.Action(type: "ignore-previous-rules")
        case "upgradescheme":
            return WebKitContentRule.Action(type: "make-https")
        default:
            return nil
        }
    }

    private static func buildASCIIURLFilter(from condition: DNRRule.Condition) -> String? {
        if let regex = condition.regexFilter, !regex.isEmpty {
            guard isASCII(regex) else { return nil }
            return regex
        }

        if let filter = condition.urlFilter, !filter.isEmpty {
            guard isASCII(filter) else { return nil }
            return convertURLFilterToWebKitRegex(filter)
        }

        if let domains = condition.requestDomains, !domains.isEmpty {
            let escaped = domains.compactMap { domain -> String? in
                guard isASCII(domain) else { return nil }
                return NSRegularExpression.escapedPattern(for: domain)
            }
            guard !escaped.isEmpty else { return nil }
            return "^https?://([^/]+\\.)?(\(escaped.joined(separator: "|")))([:/]|$)"
        }

        return ".*"
    }

    private static func convertURLFilterToWebKitRegex(_ filter: String) -> String {
        var remaining = filter
        var prefix = ""
        var suffix = ""

        if remaining.hasPrefix("||") {
            remaining.removeFirst(2)
            prefix = "^[^:]+://+([^/]+\\.)?"
        } else if remaining.hasPrefix("|") {
            remaining.removeFirst(1)
            prefix = "^"
        }

        if remaining.hasSuffix("|") {
            remaining.removeLast(1)
            suffix = "$"
        }

        var regexBody = ""
        for ch in remaining {
            switch ch {
            case "*":
                regexBody.append(".*")
            case "^":
                regexBody.append("([^a-zA-Z0-9_.%-]|$)")
            case ".", "+", "?", "(", ")", "[", "]", "{", "}", "\\", "$", "|":
                regexBody.append("\\")
                regexBody.append(ch)
            default:
                regexBody.append(ch)
            }
        }
        let result = prefix + regexBody + suffix
        return result.isEmpty ? ".*" : result
    }

    private static func mapResourceTypes(_ types: [String]?) -> [String]? {
        guard let types, !types.isEmpty else { return nil }
        var mapped: [String] = []
        for t in types {
            switch t.lowercased() {
            case "main_frame", "sub_frame":
                if !mapped.contains("document") { mapped.append("document") }
            case "stylesheet":
                if !mapped.contains("style-sheet") { mapped.append("style-sheet") }
            case "script":
                if !mapped.contains("script") { mapped.append("script") }
            case "image":
                if !mapped.contains("image") { mapped.append("image") }
            case "font":
                if !mapped.contains("font") { mapped.append("font") }
            case "xmlhttprequest", "fetch":
                if !mapped.contains("raw") { mapped.append("raw") }
            case "media":
                if !mapped.contains("media") { mapped.append("media") }
            case "ping", "csp_report", "other":
                if !mapped.contains("raw") { mapped.append("raw") }
            default:
                break
            }
        }
        return mapped.isEmpty ? nil : mapped
    }

    private static func mapLoadTypes(_ domainType: String?) -> [String]? {
        switch domainType?.lowercased() {
        case "firstparty":
            return ["first-party"]
        case "thirdparty":
            return ["third-party"]
        default:
            return nil
        }
    }

    private static func sanitizeDomain(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, isASCII(trimmed) else { return nil }
        return trimmed.hasPrefix("*.") ? "*\(trimmed.dropFirst(2))" : trimmed
    }

    private static func isASCII(_ string: String) -> Bool {
        string.utf8.allSatisfy { $0 < 0x80 }
    }
}
