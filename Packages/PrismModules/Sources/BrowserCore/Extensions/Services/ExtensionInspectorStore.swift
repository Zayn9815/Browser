import Foundation
import Observation
import PrismCore
import WebKit

@MainActor
public protocol ExtensionScriptMessageHandling: AnyObject {
    func handleExtensionConsoleMessage(_ message: WKScriptMessage)
}

/// Leak-safe @MainActor WKScriptMessageHandler for per-extension console forwarding.
@MainActor
public final class ExtensionWeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var delegate: (any ExtensionScriptMessageHandling)?

    public init(delegate: any ExtensionScriptMessageHandling) {
        self.delegate = delegate
        super.init()
    }

    public func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        delegate?.handleExtensionConsoleMessage(message)
    }
}

/// Stores a 500-entry ring buffer of console & runtime error logs per extension.
@Observable
@MainActor
public final class ExtensionInspectorStore: ExtensionScriptMessageHandling {
    public static let shared = ExtensionInspectorStore()
    public static let maxEntriesPerExtension = 500
    public static let messageHandlerName = "prismExtConsole"

    public private(set) var logsByExtension: [String: [ExtensionConsoleEntry]] = [:]
    public var selectedLevelFilter: ExtensionConsoleLevel?
    public var searchQuery: String = ""

    public init() {}

    public func makeMessageHandler() -> ExtensionWeakScriptMessageHandler {
        ExtensionWeakScriptMessageHandler(delegate: self)
    }

    public func entries(for extensionID: String?) -> [ExtensionConsoleEntry] {
        let base: [ExtensionConsoleEntry]
        if let extensionID {
            base = logsByExtension[extensionID] ?? []
        } else {
            base = logsByExtension.values.flatMap { $0 }.sorted { $0.timestamp < $1.timestamp }
        }

        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return base.filter { entry in
            if let filter = selectedLevelFilter, entry.level != filter {
                return false
            }
            if !trimmedQuery.isEmpty {
                let matchesMessage = entry.message.lowercased().contains(trimmedQuery)
                let matchesName = entry.extensionName.lowercased().contains(trimmedQuery)
                let matchesSource = entry.sourceFile?.lowercased().contains(trimmedQuery) ?? false
                return matchesMessage || matchesName || matchesSource
            }
            return true
        }
    }

    public func errorCount(for extensionID: String) -> Int {
        (logsByExtension[extensionID] ?? []).reduce(0) { $0 + ($1.level == .error ? 1 : 0) }
    }

    public func append(_ entry: ExtensionConsoleEntry) {
        var bucket = logsByExtension[entry.extensionID] ?? []
        bucket.append(entry)
        if bucket.count > Self.maxEntriesPerExtension {
            bucket.removeFirst(bucket.count - Self.maxEntriesPerExtension)
        }
        logsByExtension[entry.extensionID] = bucket
    }

    public func clear(extensionID: String? = nil) {
        if let extensionID {
            logsByExtension[extensionID] = []
        } else {
            logsByExtension.removeAll()
        }
    }

    public func handleExtensionConsoleMessage(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        let extensionID = (body["extensionId"] as? String) ?? "unknown"
        let extensionName = (body["extensionName"] as? String) ?? "Extension"
        let rawLevel = (body["level"] as? String) ?? "log"
        let level = ExtensionConsoleLevel(rawValue: rawLevel) ?? .log
        let rawText = (body["message"] as? String) ?? ""
        let sanitizedMessage = PrismLogCenter.redact(rawText, isPrivateContext: false)
        let sourceFile = body["sourceFile"] as? String
        let lineNumber = body["lineNumber"] as? Int
        let stackTrace = body["stackTrace"] as? String
        let pageURL = body["pageURL"] as? String

        let entry = ExtensionConsoleEntry(
            extensionID: extensionID,
            extensionName: extensionName,
            timestamp: Date(),
            level: level,
            message: sanitizedMessage,
            sourceFile: sourceFile,
            lineNumber: lineNumber,
            stackTrace: stackTrace,
            pageURL: pageURL
        )
        append(entry)

        if level == .error || level == .warn {
            PrismLogCenter.record(
                level == .error ? .error : .warning,
                category: .extensions,
                "[\(extensionName)] \(sanitizedMessage)"
            )
        }
    }
}
