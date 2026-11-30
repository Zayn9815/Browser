import Foundation

public enum ExtensionInstallSource: String, Codable, Sendable, Equatable {
    case unpackedBookmark
    case remoteUserscript
    case starterTemplate
    case localArchive
}

public enum ExtensionRunAt: String, Codable, Sendable, Equatable {
    case documentStart = "document_start"
    case documentEnd = "document_end"
    case documentIdle = "document_idle"
}

public struct ExtensionContentScriptManifest: Codable, Sendable, Equatable {
    public var matches: [String]
    public var excludeMatches: [String]?
    public var js: [String]?
    public var css: [String]?
    public var runAt: String?
    public var allFrames: Bool?

    enum CodingKeys: String, CodingKey {
        case matches
        case excludeMatches = "exclude_matches"
        case js
        case css
        case runAt = "run_at"
        case allFrames = "all_frames"
    }

    public init(
        matches: [String] = [],
        excludeMatches: [String]? = nil,
        js: [String]? = nil,
        css: [String]? = nil,
        runAt: String? = nil,
        allFrames: Bool? = nil
    ) {
        self.matches = matches
        self.excludeMatches = excludeMatches
        self.js = js
        self.css = css
        self.runAt = runAt
        self.allFrames = allFrames
    }
}

public struct ExtensionBackgroundManifest: Codable, Sendable, Equatable {
    public var serviceWorker: String?
    public var scripts: [String]?
    public var type: String?

    enum CodingKeys: String, CodingKey {
        case serviceWorker = "service_worker"
        case scripts
        case type
    }

    public init(serviceWorker: String? = nil, scripts: [String]? = nil, type: String? = nil) {
        self.serviceWorker = serviceWorker
        self.scripts = scripts
        self.type = type
    }
}

public struct ExtensionActionManifest: Codable, Sendable, Equatable {
    public var defaultTitle: String?
    public var defaultPopup: String?

    enum CodingKeys: String, CodingKey {
        case defaultTitle = "default_title"
        case defaultPopup = "default_popup"
    }

    public init(defaultTitle: String? = nil, defaultPopup: String? = nil) {
        self.defaultTitle = defaultTitle
        self.defaultPopup = defaultPopup
    }
}

public struct ExtensionDNRRuleResource: Codable, Sendable, Equatable {
    public var id: String
    public var enabled: Bool
    public var path: String

    public init(id: String, enabled: Bool, path: String) {
        self.id = id
        self.enabled = enabled
        self.path = path
    }
}

public struct ExtensionDNRManifest: Codable, Sendable, Equatable {
    public var ruleResources: [ExtensionDNRRuleResource]?

    enum CodingKeys: String, CodingKey {
        case ruleResources = "rule_resources"
    }

    public init(ruleResources: [ExtensionDNRRuleResource]? = nil) {
        self.ruleResources = ruleResources
    }
}

public struct UnpackedExtensionManifest: Codable, Sendable, Equatable {
    public var manifestVersion: Int
    public var name: String
    public var version: String
    public var description: String?
    public var permissions: [String]?
    public var hostPermissions: [String]?
    public var contentScripts: [ExtensionContentScriptManifest]?
    public var background: ExtensionBackgroundManifest?
    public var action: ExtensionActionManifest?
    public var declarativeNetRequest: ExtensionDNRManifest?
    public var icons: [String: String]?

    enum CodingKeys: String, CodingKey {
        case manifestVersion = "manifest_version"
        case name
        case version
        case description
        case permissions
        case hostPermissions = "host_permissions"
        case contentScripts = "content_scripts"
        case background
        case action
        case declarativeNetRequest = "declarative_net_request"
        case icons
    }

    public init(
        manifestVersion: Int = 3,
        name: String,
        version: String = "1.0.0",
        description: String? = nil,
        permissions: [String]? = nil,
        hostPermissions: [String]? = nil,
        contentScripts: [ExtensionContentScriptManifest]? = nil,
        background: ExtensionBackgroundManifest? = nil,
        action: ExtensionActionManifest? = nil,
        declarativeNetRequest: ExtensionDNRManifest? = nil,
        icons: [String: String]? = nil
    ) {
        self.manifestVersion = manifestVersion
        self.name = name
        self.version = version
        self.description = description
        self.permissions = permissions
        self.hostPermissions = hostPermissions
        self.contentScripts = contentScripts
        self.background = background
        self.action = action
        self.declarativeNetRequest = declarativeNetRequest
        self.icons = icons
    }
}

public struct UnpackedExtensionRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var version: String
    public var description: String
    public var isEnabled: Bool
    public var source: ExtensionInstallSource
    public var sourceURLString: String?
    public var bookmarkData: Data?
    public var mirrorDirectoryName: String
    public var lastSyncedAt: Date?
    public var lastReloadedAt: Date?
    public var dnrRuleCount: Int
    public var lastErrorCount: Int
    public var lastWarningCount: Int

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        version: String = "1.0.0",
        description: String = "",
        isEnabled: Bool = true,
        source: ExtensionInstallSource,
        sourceURLString: String? = nil,
        bookmarkData: Data? = nil,
        mirrorDirectoryName: String? = nil,
        lastSyncedAt: Date? = nil,
        lastReloadedAt: Date? = nil,
        dnrRuleCount: Int = 0,
        lastErrorCount: Int = 0,
        lastWarningCount: Int = 0
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.description = description
        self.isEnabled = isEnabled
        self.source = source
        self.sourceURLString = sourceURLString
        self.bookmarkData = bookmarkData
        self.mirrorDirectoryName = mirrorDirectoryName ?? id
        self.lastSyncedAt = lastSyncedAt
        self.lastReloadedAt = lastReloadedAt
        self.dnrRuleCount = dnrRuleCount
        self.lastErrorCount = lastErrorCount
        self.lastWarningCount = lastWarningCount
    }
}

public enum ManifestIssueSeverity: String, Codable, Sendable, CaseIterable {
    case error
    case warning
    case hint

    public var badgeLabel: String {
        switch self {
        case .error: return "ERROR"
        case .warning: return "WARN"
        case .hint: return "iOS HINT"
        }
    }
}

public struct ManifestValidationIssue: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let severity: ManifestIssueSeverity
    public let line: Int?
    public let column: Int?
    public let keyPath: String?
    public let message: String
    public let remediation: String?

    public init(
        id: UUID = UUID(),
        severity: ManifestIssueSeverity,
        line: Int? = nil,
        column: Int? = nil,
        keyPath: String? = nil,
        message: String,
        remediation: String? = nil
    ) {
        self.id = id
        self.severity = severity
        self.line = line
        self.column = column
        self.keyPath = keyPath
        self.message = message
        self.remediation = remediation
    }

    public var locationLabel: String? {
        guard let line else { return nil }
        if let column {
            return "Ln \(line), Col \(column)"
        }
        return "Ln \(line)"
    }
}

public struct ManifestValidationReport: Sendable, Equatable {
    public let issues: [ManifestValidationIssue]
    public let parsedManifest: UnpackedExtensionManifest?

    public init(issues: [ManifestValidationIssue], parsedManifest: UnpackedExtensionManifest?) {
        self.issues = issues
        self.parsedManifest = parsedManifest
    }

    public var errorCount: Int {
        issues.reduce(0) { $0 + ($1.severity == .error ? 1 : 0) }
    }

    public var warningCount: Int {
        issues.reduce(0) { $0 + ($1.severity == .warning ? 1 : 0) }
    }

    public var hintCount: Int {
        issues.reduce(0) { $0 + ($1.severity == .hint ? 1 : 0) }
    }

    public var isValid: Bool {
        errorCount == 0 && parsedManifest != nil
    }
}

public enum ExtensionConsoleLevel: String, Codable, Sendable, CaseIterable, Identifiable {
    case log
    case info
    case warn
    case error
    case debug

    public var id: String { rawValue }

    public var badgeLabel: String { rawValue.uppercased() }
}

public struct ExtensionConsoleEntry: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let extensionID: String
    public let extensionName: String
    public let timestamp: Date
    public let level: ExtensionConsoleLevel
    public let message: String
    public let sourceFile: String?
    public let lineNumber: Int?
    public let stackTrace: String?
    public let pageURL: String?

    public init(
        id: UUID = UUID(),
        extensionID: String,
        extensionName: String,
        timestamp: Date = Date(),
        level: ExtensionConsoleLevel,
        message: String,
        sourceFile: String? = nil,
        lineNumber: Int? = nil,
        stackTrace: String? = nil,
        pageURL: String? = nil
    ) {
        self.id = id
        self.extensionID = extensionID
        self.extensionName = extensionName
        self.timestamp = timestamp
        self.level = level
        self.message = message
        self.sourceFile = sourceFile
        self.lineNumber = lineNumber
        self.stackTrace = stackTrace
        self.pageURL = pageURL
    }
}

public enum ExtensionTemplateKind: String, CaseIterable, Identifiable, Sendable {
    case darkModeTweaker
    case elementHider
    case pageEnhancer
    case fetchLogger

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .darkModeTweaker: return "Custom CSS & Theme Tweaker"
        case .elementHider: return "Element Hider & Distraction Blocker"
        case .pageEnhancer: return "Page Enhancer Userscript"
        case .fetchLogger: return "API & Fetch Inspector"
        }
    }

    public var subtitle: String {
        switch self {
        case .darkModeTweaker: return "Injects clean CSS overrides with live hot-reload cleanup."
        case .elementHider: return "Removes banners/overlays using MutationObserver + DNR."
        case .pageEnhancer: return "Adds keyboard shortcuts & DOM helpers at document_end."
        case .fetchLogger: return "Logs matching JSON API responses to the extension console."
        }
    }

    public var systemImage: String {
        switch self {
        case .darkModeTweaker: return "paintbrush.pointed"
        case .elementHider: return "eye.slash"
        case .pageEnhancer: return "wand.and.stars"
        case .fetchLogger: return "waveform.path.ecg"
        }
    }
}

public struct ExtensionSyncDiffReport: Sendable, Equatable {
    public let extensionID: String
    public let addedFiles: [String]
    public let modifiedFiles: [String]
    public let removedFiles: [String]
    public let unchangedCount: Int
    public let isBookmarkStale: Bool
    public let refreshedBookmarkData: Data?
    public let syncedAt: Date

    public var hasChanges: Bool {
        !addedFiles.isEmpty || !modifiedFiles.isEmpty || !removedFiles.isEmpty
    }
}

public struct ExtensionHotReloadResult: Sendable, Equatable {
    public let extensionID: String
    public let syncDiff: ExtensionSyncDiffReport?
    public let validationReport: ManifestValidationReport
    public let dnrRuleCount: Int
    public let reinjectedTabCount: Int
    public let durationMs: Int
    public let succeeded: Bool
    public let errorMessage: String?
}
