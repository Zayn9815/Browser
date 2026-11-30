import Foundation

public enum DevToolsTab: String, CaseIterable, Identifiable, Sendable {
    case console
    case network
    case elements
    case storage
    case overrides

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .console: return "Console"
        case .network: return "Network"
        case .elements: return "Elements"
        case .storage: return "Storage"
        case .overrides: return "Overrides"
        }
    }

    public var systemImage: String {
        switch self {
        case .console: return "terminal"
        case .network: return "arrow.up.arrow.down.circle"
        case .elements: return "viewfinder"
        case .storage: return "cylinder.split.1x2"
        case .overrides: return "slider.horizontal.3"
        }
    }
}

public enum DevToolsExecutionContext: Hashable, Identifiable, Sendable {
    case page
    case extensionWorld(id: String, name: String)

    public var id: String {
        switch self {
        case .page: return "page"
        case .extensionWorld(let id, _): return "prism.ext.\(id)"
        }
    }

    public var displayName: String {
        switch self {
        case .page: return "Page (.page)"
        case .extensionWorld(_, let name): return "Ext: \(name)"
        }
    }
}

public enum DevToolsConsoleLevel: String, Codable, Sendable, CaseIterable, Identifiable {
    case log
    case info
    case warn
    case error
    case debug
    case input
    case result

    public var id: String { rawValue }

    public var badgeLabel: String {
        switch self {
        case .input: return ">"
        case .result: return "←"
        default: return rawValue.uppercased()
        }
    }
}

public struct DevToolsConsoleEntry: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let level: DevToolsConsoleLevel
    public let contextLabel: String
    public let message: String
    public let stackTrace: String?
    public let isEvaluationError: Bool

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: DevToolsConsoleLevel,
        contextLabel: String,
        message: String,
        stackTrace: String? = nil,
        isEvaluationError: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.contextLabel = contextLabel
        self.message = message
        self.stackTrace = stackTrace
        self.isEvaluationError = isEvaluationError
    }
}

public struct DevToolsNetworkEntry: Identifiable, Sendable, Equatable {
    public let id: String
    public let transport: String
    public let method: String
    public let url: String
    public var statusCode: Int?
    public var mimeType: String
    public let startTime: Date
    public var durationMs: Int?
    public var requestHeaders: [String: String]
    public var responseHeaders: [String: String]
    public var responsePreview: String
    public var responseSizeBytes: Int
    public var isFailed: Bool
    public var isComplete: Bool

    public init(
        id: String,
        transport: String,
        method: String,
        url: String,
        statusCode: Int? = nil,
        mimeType: String = "",
        startTime: Date = Date(),
        durationMs: Int? = nil,
        requestHeaders: [String: String] = [:],
        responseHeaders: [String: String] = [:],
        responsePreview: String = "",
        responseSizeBytes: Int = 0,
        isFailed: Bool = false,
        isComplete: Bool = false
    ) {
        self.id = id
        self.transport = transport
        self.method = method
        self.url = url
        self.statusCode = statusCode
        self.mimeType = mimeType
        self.startTime = startTime
        self.durationMs = durationMs
        self.requestHeaders = requestHeaders
        self.responseHeaders = responseHeaders
        self.responsePreview = responsePreview
        self.responseSizeBytes = responseSizeBytes
        self.isFailed = isFailed
        self.isComplete = isComplete
    }
}

public struct DevToolsElementRect: Sendable, Equatable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int

    public init(x: Int = 0, y: Int = 0, width: Int = 0, height: Int = 0) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct DevToolsElementNode: Sendable, Equatable {
    public let selector: String
    public let tagName: String
    public let idAttribute: String
    public let classList: [String]
    public let attributes: [String: String]
    public let textPreview: String
    public let outerHTMLPreview: String
    public let boundingRect: DevToolsElementRect
    public let computedStyles: [String: String]

    public init(
        selector: String,
        tagName: String,
        idAttribute: String = "",
        classList: [String] = [],
        attributes: [String: String] = [:],
        textPreview: String = "",
        outerHTMLPreview: String = "",
        boundingRect: DevToolsElementRect = DevToolsElementRect(),
        computedStyles: [String: String] = [:]
    ) {
        self.selector = selector
        self.tagName = tagName
        self.idAttribute = idAttribute
        self.classList = classList
        self.attributes = attributes
        self.textPreview = textPreview
        self.outerHTMLPreview = outerHTMLPreview
        self.boundingRect = boundingRect
        self.computedStyles = computedStyles
    }
}

public enum DevToolsStorageArea: String, CaseIterable, Identifiable, Sendable {
    case cookies
    case localStorage
    case sessionStorage

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cookies: return "Cookies"
        case .localStorage: return "localStorage"
        case .sessionStorage: return "sessionStorage"
        }
    }
}

public struct DevToolsCookieItem: Identifiable, Sendable, Equatable {
    public var id: String { "\(domain)|\(path)|\(name)" }
    public let name: String
    public let value: String
    public let domain: String
    public let path: String
    public let expiresDate: Date?
    public let isSecure: Bool
    public let isHTTPOnly: Bool

    public init(
        name: String,
        value: String,
        domain: String,
        path: String,
        expiresDate: Date? = nil,
        isSecure: Bool = false,
        isHTTPOnly: Bool = false
    ) {
        self.name = name
        self.value = value
        self.domain = domain
        self.path = path
        self.expiresDate = expiresDate
        self.isSecure = isSecure
        self.isHTTPOnly = isHTTPOnly
    }
}

public struct DevToolsStorageItem: Identifiable, Sendable, Equatable {
    public var id: String { "\(area.rawValue)|\(key)" }
    public let area: DevToolsStorageArea
    public let key: String
    public let value: String

    public init(area: DevToolsStorageArea, key: String, value: String) {
        self.area = area
        self.key = key
        self.value = value
    }
}

public enum DevToolsUserAgentPreset: String, CaseIterable, Identifiable, Sendable {
    case defaultMobile
    case safariDesktop
    case chromeDesktop
    case googlebot

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .defaultMobile: return "Default (iOS Safari)"
        case .safariDesktop: return "macOS Safari"
        case .chromeDesktop: return "Desktop Chrome"
        case .googlebot: return "Googlebot Mobile"
        }
    }

    public var userAgentString: String? {
        switch self {
        case .defaultMobile:
            return nil
        case .safariDesktop:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        case .chromeDesktop:
            return "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
        case .googlebot:
            return "Mozilla/5.0 (Linux; Android 6.0.1; Nexus 5X Build/MMB29P) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)"
        }
    }
}

public struct DevToolsOverridesState: Sendable, Equatable {
    public var userAgentPreset: DevToolsUserAgentPreset = .defaultMobile
    public var customUserAgent: String = ""
    public var disableCache: Bool = false
    public var forceDarkMode: Bool = false
    public var blockJavaScript: Bool = false

    public init() {}
}
