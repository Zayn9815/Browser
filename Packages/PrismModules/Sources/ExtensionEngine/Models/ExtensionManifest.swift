import Foundation

public struct ExtensionManifest: Sendable, Codable, Equatable {
    public var manifestVersion: Int
    public var name: String
    public var version: String
    public var description: String?
    public var defaultLocale: String?
    public var icons: [String: String]?
    public var permissions: [String]?
    public var optionalPermissions: [String]?
    public var hostPermissions: [String]?
    public var contentScripts: [ManifestContentScript]?
    public var background: ManifestBackground?
    public var action: ManifestAction?
    public var browserAction: ManifestAction?
    public var pageAction: ManifestAction?
    public var optionsUI: ManifestOptionsUI?
    public var optionsPage: String?
    public var webAccessibleResources: ManifestWebAccessibleResources?
    public var declarativeNetRequest: ManifestDeclarativeNetRequest?
    public var contentSecurityPolicy: ManifestContentSecurityPolicy?

    enum CodingKeys: String, CodingKey {
        case manifestVersion = "manifest_version"
        case name
        case version
        case description
        case defaultLocale = "default_locale"
        case icons
        case permissions
        case optionalPermissions = "optional_permissions"
        case hostPermissions = "host_permissions"
        case contentScripts = "content_scripts"
        case background
        case action
        case browserAction = "browser_action"
        case pageAction = "page_action"
        case optionsUI = "options_ui"
        case optionsPage = "options_page"
        case webAccessibleResources = "web_accessible_resources"
        case declarativeNetRequest = "declarative_net_request"
        case contentSecurityPolicy = "content_security_policy"
    }

    public init(
        manifestVersion: Int,
        name: String,
        version: String,
        description: String? = nil,
        defaultLocale: String? = nil,
        icons: [String: String]? = nil,
        permissions: [String]? = nil,
        optionalPermissions: [String]? = nil,
        hostPermissions: [String]? = nil,
        contentScripts: [ManifestContentScript]? = nil,
        background: ManifestBackground? = nil,
        action: ManifestAction? = nil,
        browserAction: ManifestAction? = nil,
        pageAction: ManifestAction? = nil,
        optionsUI: ManifestOptionsUI? = nil,
        optionsPage: String? = nil,
        webAccessibleResources: ManifestWebAccessibleResources? = nil,
        declarativeNetRequest: ManifestDeclarativeNetRequest? = nil,
        contentSecurityPolicy: ManifestContentSecurityPolicy? = nil
    ) {
        self.manifestVersion = manifestVersion
        self.name = name
        self.version = version
        self.description = description
        self.defaultLocale = defaultLocale
        self.icons = icons
        self.permissions = permissions
        self.optionalPermissions = optionalPermissions
        self.hostPermissions = hostPermissions
        self.contentScripts = contentScripts
        self.background = background
        self.action = action
        self.browserAction = browserAction
        self.pageAction = pageAction
        self.optionsUI = optionsUI
        self.optionsPage = optionsPage
        self.webAccessibleResources = webAccessibleResources
        self.declarativeNetRequest = declarativeNetRequest
        self.contentSecurityPolicy = contentSecurityPolicy
    }

    public var effectiveAction: ManifestAction? {
        action ?? browserAction ?? pageAction
    }

    public var effectiveOptionsPath: String? {
        optionsUI?.page ?? optionsPage
    }

    public var preferredIconPath: String? {
        guard let icons, !icons.isEmpty else { return nil }
        let preferredSizes = ["128", "96", "64", "48", "32", "16"]
        for size in preferredSizes {
            if let path = icons[size] {
                return path
            }
        }
        return icons.values.first
    }

    public var allRequestedPermissions: [String] {
        var combined: [String] = []
        if let permissions { combined.append(contentsOf: permissions) }
        if let hostPermissions { combined.append(contentsOf: hostPermissions) }
        return combined
    }
}

public struct ManifestContentScript: Sendable, Codable, Equatable {
    public var matches: [String]
    public var excludeMatches: [String]?
    public var includeGlobs: [String]?
    public var excludeGlobs: [String]?
    public var js: [String]?
    public var css: [String]?
    public var runAt: String?
    public var allFrames: Bool?
    public var matchAboutBlank: Bool?
    public var world: String?

    enum CodingKeys: String, CodingKey {
        case matches
        case excludeMatches = "exclude_matches"
        case includeGlobs = "include_globs"
        case excludeGlobs = "exclude_globs"
        case js
        case css
        case runAt = "run_at"
        case allFrames = "all_frames"
        case matchAboutBlank = "match_about_blank"
        case world
    }

    public init(
        matches: [String],
        excludeMatches: [String]? = nil,
        includeGlobs: [String]? = nil,
        excludeGlobs: [String]? = nil,
        js: [String]? = nil,
        css: [String]? = nil,
        runAt: String? = nil,
        allFrames: Bool? = nil,
        matchAboutBlank: Bool? = nil,
        world: String? = nil
    ) {
        self.matches = matches
        self.excludeMatches = excludeMatches
        self.includeGlobs = includeGlobs
        self.excludeGlobs = excludeGlobs
        self.js = js
        self.css = css
        self.runAt = runAt
        self.allFrames = allFrames
        self.matchAboutBlank = matchAboutBlank
        self.world = world
    }

    public var resolvedRunAt: ExtensionRunAt {
        ExtensionRunAt(parsing: runAt)
    }
}

public struct ManifestBackground: Sendable, Codable, Equatable {
    public var serviceWorker: String?
    public var scripts: [String]?
    public var page: String?
    public var persistent: Bool?
    public var type: String?

    enum CodingKeys: String, CodingKey {
        case serviceWorker = "service_worker"
        case scripts
        case page
        case persistent
        case type
    }

    public init(
        serviceWorker: String? = nil,
        scripts: [String]? = nil,
        page: String? = nil,
        persistent: Bool? = nil,
        type: String? = nil
    ) {
        self.serviceWorker = serviceWorker
        self.scripts = scripts
        self.page = page
        self.persistent = persistent
        self.type = type
    }

    public var hasBackgroundTarget: Bool {
        if let serviceWorker, !serviceWorker.isEmpty { return true }
        if let page, !page.isEmpty { return true }
        if let scripts, !scripts.isEmpty { return true }
        return false
    }
}

public struct ManifestAction: Sendable, Codable, Equatable {
    public var defaultPopup: String?
    public var defaultTitle: String?
    public var defaultIcon: ManifestIconValue?

    enum CodingKeys: String, CodingKey {
        case defaultPopup = "default_popup"
        case defaultTitle = "default_title"
        case defaultIcon = "default_icon"
    }

    public init(
        defaultPopup: String? = nil,
        defaultTitle: String? = nil,
        defaultIcon: ManifestIconValue? = nil
    ) {
        self.defaultPopup = defaultPopup
        self.defaultTitle = defaultTitle
        self.defaultIcon = defaultIcon
    }
}

public enum ManifestIconValue: Sendable, Codable, Equatable {
    case single(String)
    case sized([String: String])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let single = try? container.decode(String.self) {
            self = .single(single)
        } else if let sized = try? container.decode([String: String].self) {
            self = .sized(sized)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Expected String or [String: String] for default_icon"
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .single(let path):
            try container.encode(path)
        case .sized(let map):
            try container.encode(map)
        }
    }

    public var preferredPath: String? {
        switch self {
        case .single(let path):
            return path
        case .sized(let map):
            for size in ["128", "96", "64", "48", "32", "16"] {
                if let path = map[size] { return path }
            }
            return map.values.first
        }
    }
}

public struct ManifestOptionsUI: Sendable, Codable, Equatable {
    public var page: String
    public var openInTab: Bool?

    enum CodingKeys: String, CodingKey {
        case page
        case openInTab = "open_in_tab"
    }

    public init(page: String, openInTab: Bool? = nil) {
        self.page = page
        self.openInTab = openInTab
    }
}

public enum ManifestWebAccessibleResources: Sendable, Codable, Equatable {
    case mv2([String])
    case mv3([WebAccessibleResourceEntry])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let paths = try? container.decode([String].self) {
            self = .mv2(paths)
        } else if let entries = try? container.decode([WebAccessibleResourceEntry].self) {
            self = .mv3(entries)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Expected [String] or [WebAccessibleResourceEntry] for web_accessible_resources"
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .mv2(let paths):
            try container.encode(paths)
        case .mv3(let entries):
            try container.encode(entries)
        }
    }
}

public struct WebAccessibleResourceEntry: Sendable, Codable, Equatable {
    public var resources: [String]
    public var matches: [String]?
    public var extensionIds: [String]?
    public var useDynamicURL: Bool?

    enum CodingKeys: String, CodingKey {
        case resources
        case matches
        case extensionIds = "extension_ids"
        case useDynamicURL = "use_dynamic_url"
    }

    public init(
        resources: [String],
        matches: [String]? = nil,
        extensionIds: [String]? = nil,
        useDynamicURL: Bool? = nil
    ) {
        self.resources = resources
        self.matches = matches
        self.extensionIds = extensionIds
        self.useDynamicURL = useDynamicURL
    }
}

public struct ManifestDeclarativeNetRequest: Sendable, Codable, Equatable {
    public var ruleResources: [ManifestDNRRuleResource]

    enum CodingKeys: String, CodingKey {
        case ruleResources = "rule_resources"
    }

    public init(ruleResources: [ManifestDNRRuleResource]) {
        self.ruleResources = ruleResources
    }
}

public struct ManifestDNRRuleResource: Sendable, Codable, Equatable {
    public var id: String
    public var enabled: Bool
    public var path: String

    public init(id: String, enabled: Bool, path: String) {
        self.id = id
        self.enabled = enabled
        self.path = path
    }
}

public enum ManifestContentSecurityPolicy: Sendable, Codable, Equatable {
    case mv2(String)
    case mv3(extensionPages: String?, sandbox: String?)

    enum CodingKeys: String, CodingKey {
        case extensionPages = "extension_pages"
        case sandbox
    }

    public init(from decoder: any Decoder) throws {
        let single = try decoder.singleValueContainer()
        if let str = try? single.decode(String.self) {
            self = .mv2(str)
            return
        }
        let keyed = try decoder.container(keyedBy: CodingKeys.self)
        let pages = try keyed.decodeIfPresent(String.self, forKey: .extensionPages)
        let sandbox = try keyed.decodeIfPresent(String.self, forKey: .sandbox)
        self = .mv3(extensionPages: pages, sandbox: sandbox)
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .mv2(let policy):
            var container = encoder.singleValueContainer()
            try container.encode(policy)
        case .mv3(let pages, let sandbox):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(pages, forKey: .extensionPages)
            try container.encodeIfPresent(sandbox, forKey: .sandbox)
        }
    }

    public var resolvedExtensionPagesPolicy: String {
        switch self {
        case .mv2(let policy):
            return policy
        case .mv3(let pages, _):
            return pages ?? "script-src 'self'; object-src 'self';"
        }
    }
}
