import Foundation
import WebKit

@MainActor
public final class ExtensionBackgroundHost {
    public static let defaultIdleSuspendSeconds: TimeInterval = 30

    private let schemeHandler: ExtensionSchemeHandler
    private let replyHandler: WeakExtensionReplyHandler
    private let idleSuspendSeconds: TimeInterval

    private var activeWebViews: [String: WKWebView] = [:]
    private var idleTasks: [String: Task<Void, Never>] = [:]

    public init(
        schemeHandler: ExtensionSchemeHandler,
        replyHandler: WeakExtensionReplyHandler,
        idleSuspendSeconds: TimeInterval = ExtensionBackgroundHost.defaultIdleSuspendSeconds
    ) {
        self.schemeHandler = schemeHandler
        self.replyHandler = replyHandler
        self.idleSuspendSeconds = idleSuspendSeconds
    }

    public func isRunning(extensionID: String) -> Bool {
        activeWebViews[extensionID] != nil
    }

    public func ensureStarted(for ext: InstalledExtension) async -> WKWebView? {
        guard ext.isEnabled,
              ext.kind == .webExtension,
              let background = ext.manifest?.background,
              background.hasBackgroundTarget
        else {
            return nil
        }

        if let existing = activeWebViews[ext.id] {
            resetIdleTimer(for: ext.id)
            return existing
        }

        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(schemeHandler, forURLScheme: ExtensionSchemeHandler.scheme)

        let controller = config.userContentController
        let world = WKContentWorld.page
        controller.addScriptMessageHandler(replyHandler, contentWorld: world, name: ExtensionMessageBus.handlerName)

        if let bridgeJS = Self.loadBridgeScript(extensionID: ext.id) {
            let script = WKUserScript(source: bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world)
            controller.addUserScript(script)
        }

        let webView = WKWebView(frame: .zero, configuration: config)
        activeWebViews[ext.id] = webView

        if let page = background.page, !page.isEmpty {
            let clean = page.hasPrefix("/") ? String(page.dropFirst()) : page
            if let url = URL(string: "\(ExtensionSchemeHandler.scheme)://\(ext.id)/\(clean)") {
                webView.load(URLRequest(url: url))
            }
        } else {
            let scripts = background.serviceWorker.map { [$0] } ?? background.scripts ?? []
            let tags = scripts.map { raw -> String in
                let clean = raw.hasPrefix("/") ? String(raw.dropFirst()) : raw
                let escaped = clean
                    .replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "\"", with: "&quot;")
                let typeAttr = (background.type == "module") ? " type=\"module\"" : ""
                return "<script\(typeAttr) src=\"\(ExtensionSchemeHandler.scheme)://\(ext.id)/\(escaped)\"></script>"
            }.joined(separator: "\n")
            let html = "<!doctype html><html><head><meta charset=\"utf-8\"></head><body>\(tags)</body></html>"
            let baseURL = URL(string: "\(ExtensionSchemeHandler.scheme)://\(ext.id)/_generated_background_page.html")
            webView.loadHTMLString(html, baseURL: baseURL)
        }

        resetIdleTimer(for: ext.id)
        return webView
    }

    public func dispatchRuntimeMessage(to ext: InstalledExtension, payloadJSON: String) async -> Any? {
        guard let webView = await ensureStarted(for: ext) else {
            return nil
        }
        resetIdleTimer(for: ext.id)
        let js = """
        (function() {
            if (window.__prismDispatchRuntimeMessage) {
                return window.__prismDispatchRuntimeMessage(\(payloadJSON));
            }
            return null;
        })();
        """
        return try? await webView.evaluateJavaScript(js)
    }

    public func suspend(extensionID: String) {
        idleTasks[extensionID]?.cancel()
        idleTasks.removeValue(forKey: extensionID)
        if let webView = activeWebViews.removeValue(forKey: extensionID) {
            webView.stopLoading()
            webView.configuration.userContentController.removeAllScriptMessageHandlers()
            webView.configuration.userContentController.removeAllUserScripts()
        }
    }

    public func suspendAll() {
        for id in Array(activeWebViews.keys) {
            suspend(extensionID: id)
        }
    }

    private func resetIdleTimer(for extensionID: String) {
        idleTasks[extensionID]?.cancel()
        let seconds = idleSuspendSeconds
        idleTasks[extensionID] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.suspend(extensionID: extensionID)
        }
    }

    private static func loadBridgeScript(extensionID: String) -> String? {
        guard let url = Bundle.module.url(forResource: "PrismWebExtBridge", withExtension: "js"),
              let template = try? String(contentsOf: url, encoding: .utf8)
        else {
            return nil
        }
        let escapedID = extensionID
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "window.__PRISM_EXTENSION_ID__ = \"\(escapedID)\";\n" + template
    }
}
