import Foundation
import Observation
import PrismCore
import WebKit

@MainActor
public protocol DevToolsScriptMessageHandling: AnyObject {
    func handleDevToolsMessage(_ message: WKScriptMessage)
}

/// Leak-safe @MainActor WKScriptMessageHandler for DevToolsBridge messages.
@MainActor
public final class DevToolsWeakMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var delegate: (any DevToolsScriptMessageHandling)?

    public init(delegate: any DevToolsScriptMessageHandling) {
        self.delegate = delegate
        super.init()
    }

    public func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        delegate?.handleDevToolsMessage(message)
    }
}

@Observable
@MainActor
public final class DevToolsSessionStore: DevToolsScriptMessageHandling {
    public static let shared = DevToolsSessionStore()
    public static let maxEntries = 500
    public static let consoleHandlerName = "prismDevToolsConsole"
    public static let networkHandlerName = "prismDevToolsNetwork"
    public static let elementHandlerName = "prismDevToolsElement"

    public var activeTab: DevToolsTab = .console
    public var selectedContext: DevToolsExecutionContext = .page
    public var availableExtensions: [(id: String, name: String)] = []
    public var preserveLogsOnNavigate: Bool = false

    public private(set) var boundTabID: UUID?
    public private(set) var currentPageURLString: String = ""
    public private(set) var consoleEntries: [DevToolsConsoleEntry] = []
    public private(set) var networkEntries: [DevToolsNetworkEntry] = []
    public private(set) var selectedElement: DevToolsElementNode?
    public private(set) var isElementPickerActive: Bool = false

    public private(set) var cookies: [DevToolsCookieItem] = []
    public private(set) var localStorageItems: [DevToolsStorageItem] = []
    public private(set) var sessionStorageItems: [DevToolsStorageItem] = []
    public var overrides: DevToolsOverridesState = DevToolsOverridesState()

    public var consoleFilterText: String = ""
    public var consoleLevelFilter: DevToolsConsoleLevel?
    public var networkFilterText: String = ""
    public var replHistory: [String] = []

    public weak var boundWebView: WKWebView?

    public init() {}

    public static func makeBridgeUserScript() -> WKUserScript? {
        guard let url = Bundle.module.url(forResource: "DevToolsBridge.user", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        return WKUserScript(
            source: source,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        )
    }

    public func registerMessageHandlers(on controller: WKUserContentController) {
        let handler = DevToolsWeakMessageHandler(delegate: self)
        controller.removeScriptMessageHandler(forName: Self.consoleHandlerName)
        controller.removeScriptMessageHandler(forName: Self.networkHandlerName)
        controller.removeScriptMessageHandler(forName: Self.elementHandlerName)
        controller.add(handler, name: Self.consoleHandlerName)
        controller.add(handler, name: Self.networkHandlerName)
        controller.add(handler, name: Self.elementHandlerName)
    }

    public func bind(webView: WKWebView?, tabID: UUID?, extensions: [(id: String, name: String)] = []) {
        self.boundWebView = webView
        self.boundTabID = tabID
        self.currentPageURLString = webView?.url?.absoluteString ?? ""
        self.availableExtensions = extensions
    }

    public func onPageNavigationCommitted(url: URL?) {
        currentPageURLString = url?.absoluteString ?? ""
        isElementPickerActive = false
        if !preserveLogsOnNavigate {
            consoleEntries.removeAll()
            networkEntries.removeAll()
        }
    }

    // MARK: - REPL Evaluation (.page or prism.ext.<id>)

    public func evaluateJavaScript(_ rawExpression: String) async {
        let expression = rawExpression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expression.isEmpty else { return }

        if replHistory.last != expression {
            replHistory.append(expression)
            if replHistory.count > 100 {
                replHistory.removeFirst()
            }
        }

        let contextLabel = selectedContext.displayName
        appendConsoleEntry(DevToolsConsoleEntry(
            level: .input,
            contextLabel: contextLabel,
            message: expression
        ))

        guard let webView = boundWebView else {
            appendConsoleEntry(DevToolsConsoleEntry(
                level: .error,
                contextLabel: contextLabel,
                message: "No active WebView bound to DevTools.",
                isEvaluationError: true
            ))
            return
        }

        let world: WKContentWorld
        switch selectedContext {
        case .page:
            world = .page
        case .extensionWorld(let id, _):
            world = .world(name: "prism.ext.\(id)")
        }

        let wrappedScript = """
        (() => {
          try {
            const __res = (0, eval)(\(Self.jsStringLiteral(expression)));
            if (__res === undefined) return 'undefined';
            if (__res === null) return 'null';
            if (typeof __res === 'object') {
              try { return JSON.stringify(__res, null, 2); } catch (_) { return String(__res); }
            }
            return String(__res);
          } catch (e) {
            return '__PRISM_ERR__:' + (e && e.stack ? e.stack : String(e));
          }
        })()
        """

        do {
            let result = try await webView.evaluateJavaScript(wrappedScript, in: nil, contentWorld: world)
            let text = (result as? String) ?? String(describing: result ?? "undefined")
            if text.hasPrefix("__PRISM_ERR__:") {
                let errText = String(text.dropFirst("__PRISM_ERR__:".count))
                appendConsoleEntry(DevToolsConsoleEntry(
                    level: .error,
                    contextLabel: contextLabel,
                    message: PrismLogCenter.redact(errText),
                    isEvaluationError: true
                ))
            } else {
                appendConsoleEntry(DevToolsConsoleEntry(
                    level: .result,
                    contextLabel: contextLabel,
                    message: PrismLogCenter.redact(text)
                ))
            }
        } catch {
            appendConsoleEntry(DevToolsConsoleEntry(
                level: .error,
                contextLabel: contextLabel,
                message: error.localizedDescription,
                isEvaluationError: true
            ))
        }
    }

    // MARK: - Element Picker & Inspector

    public func toggleElementPicker() async {
        if isElementPickerActive {
            await stopElementPicker()
        } else {
            await startElementPicker()
        }
    }

    public func startElementPicker() async {
        guard let webView = boundWebView else { return }
        isElementPickerActive = true
        _ = try? await webView.evaluateJavaScript("window.__prismDevTools?.startPicker?.()", in: nil, contentWorld: .page)
    }

    public func stopElementPicker() async {
        isElementPickerActive = false
        guard let webView = boundWebView else { return }
        _ = try? await webView.evaluateJavaScript("window.__prismDevTools?.stopPicker?.()", in: nil, contentWorld: .page)
    }

    public func inspectSelector(_ selector: String) async {
        guard let webView = boundWebView else { return }
        let trimmed = selector.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let js = "window.__prismDevTools?.inspectSelector?.(\(Self.jsStringLiteral(trimmed)))"
        if let dict = try? await webView.evaluateJavaScript(js, in: nil, contentWorld: .page) as? [String: Any] {
            selectedElement = Self.parseElementNode(from: dict)
        }
    }

    // MARK: - Storage (WKHTTPCookieStore + localStorage + sessionStorage)

    public func refreshCookies() async {
        guard let webView = boundWebView else {
            cookies = []
            return
        }
        let store = webView.configuration.websiteDataStore.httpCookieStore
        let allCookies = await store.allCookies()
        let host = webView.url?.host?.lowercased() ?? ""
        let relevant = allCookies.filter { cookie in
            guard !host.isEmpty else { return true }
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return host == domain || host.hasSuffix("." + domain)
        }
        cookies = relevant.map {
            DevToolsCookieItem(
                name: $0.name,
                value: $0.value,
                domain: $0.domain,
                path: $0.path,
                expiresDate: $0.expiresDate,
                isSecure: $0.isSecure,
                isHTTPOnly: $0.isHTTPOnly
            )
        }.sorted { $0.name < $1.name }
    }

    public func deleteCookie(_ item: DevToolsCookieItem) async {
        guard let webView = boundWebView else { return }
        let store = webView.configuration.websiteDataStore.httpCookieStore
        let all = await store.allCookies()
        for cookie in all where cookie.name == item.name && cookie.domain == item.domain && cookie.path == item.path {
            await store.deleteCookie(cookie)
        }
        await refreshCookies()
    }

    public func setCookie(name: String, value: String, domain: String? = nil) async {
        guard let webView = boundWebView else { return }
        let targetDomain = (domain?.isEmpty == false ? domain : webView.url?.host) ?? "localhost"
        let props: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: targetDomain,
            .path: "/",
        ]
        if let cookie = HTTPCookie(properties: props) {
            await webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
            await refreshCookies()
        }
    }

    public func refreshWebStorage() async {
        guard let webView = boundWebView else {
            localStorageItems = []
            sessionStorageItems = []
            return
        }
        guard let snapshot = try? await webView.evaluateJavaScript(
            "window.__prismDevTools?.getStorageSnapshot?.()",
            in: nil,
            contentWorld: .page
        ) as? [String: Any] else {
            return
        }

        localStorageItems = Self.parseStorageItems(snapshot["localStorage"], area: .localStorage)
        sessionStorageItems = Self.parseStorageItems(snapshot["sessionStorage"], area: .sessionStorage)
    }

    public func setWebStorageItem(area: DevToolsStorageArea, key: String, value: String) async {
        guard area == .localStorage || area == .sessionStorage,
              let webView = boundWebView else { return }
        let areaName = area == .sessionStorage ? "sessionStorage" : "localStorage"
        let js = "window.__prismDevTools?.setStorageItem?.(\(Self.jsStringLiteral(areaName)), \(Self.jsStringLiteral(key)), \(Self.jsStringLiteral(value)))"
        _ = try? await webView.evaluateJavaScript(js, in: nil, contentWorld: .page)
        await refreshWebStorage()
    }

    public func removeWebStorageItem(_ item: DevToolsStorageItem) async {
        guard item.area == .localStorage || item.area == .sessionStorage,
              let webView = boundWebView else { return }
        let areaName = item.area == .sessionStorage ? "sessionStorage" : "localStorage"
        let js = "window.__prismDevTools?.removeStorageItem?.(\(Self.jsStringLiteral(areaName)), \(Self.jsStringLiteral(item.key)))"
        _ = try? await webView.evaluateJavaScript(js, in: nil, contentWorld: .page)
        await refreshWebStorage()
    }

    public func clearWebStorage(area: DevToolsStorageArea) async {
        guard let webView = boundWebView else { return }
        if area == .cookies {
            for cookie in cookies {
                await deleteCookie(cookie)
            }
            return
        }
        let areaName = area == .sessionStorage ? "sessionStorage" : "localStorage"
        _ = try? await webView.evaluateJavaScript(
            "window.__prismDevTools?.clearStorage?.(\(Self.jsStringLiteral(areaName)))",
            in: nil,
            contentWorld: .page
        )
        await refreshWebStorage()
    }

    // MARK: - Overrides

    public func applyUserAgentOverride() {
        guard let webView = boundWebView else { return }
        let custom = overrides.customUserAgent.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            webView.customUserAgent = custom
        } else {
            webView.customUserAgent = overrides.userAgentPreset.userAgentString
        }
    }

    public func clearConsole() {
        consoleEntries.removeAll()
    }

    public func clearNetwork() {
        networkEntries.removeAll()
    }

    // MARK: - Message Handling

    public func handleDevToolsMessage(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }

        switch message.name {
        case Self.consoleHandlerName:
            let rawLevel = (body["level"] as? String) ?? "log"
            if rawLevel == "clear" {
                consoleEntries.removeAll()
                return
            }
            let level = DevToolsConsoleLevel(rawValue: rawLevel) ?? .log
            let rawMsg = (body["message"] as? String) ?? ""
            let stack = body["stackTrace"] as? String
            appendConsoleEntry(DevToolsConsoleEntry(
                level: level,
                contextLabel: "Page",
                message: PrismLogCenter.redact(rawMsg),
                stackTrace: stack,
                isEvaluationError: level == .error
            ))

        case Self.networkHandlerName:
            handleNetworkPayload(body)

        case Self.elementHandlerName:
            isElementPickerActive = false
            selectedElement = Self.parseElementNode(from: body)

        default:
            break
        }
    }

    private func handleNetworkPayload(_ body: [String: Any]) {
        let phase = (body["phase"] as? String) ?? "end"
        let requestID = (body["requestId"] as? String) ?? UUID().uuidString
        let transport = (body["transport"] as? String) ?? "fetch"
        let method = (body["method"] as? String) ?? "GET"
        let url = PrismLogCenter.redact((body["url"] as? String) ?? "")
        let reqHeaders = body["requestHeaders"] as? [String: String] ?? [:]

        if phase == "start" {
            let entry = DevToolsNetworkEntry(
                id: requestID,
                transport: transport,
                method: method,
                url: url,
                requestHeaders: reqHeaders,
                isComplete: false
            )
            appendNetworkEntry(entry)
            return
        }

        let statusCode = body["statusCode"] as? Int
        let mimeType = (body["mimeType"] as? String) ?? ""
        let durationMs = body["durationMs"] as? Int
        let resHeaders = body["responseHeaders"] as? [String: String] ?? [:]
        let preview = PrismLogCenter.redact((body["responsePreview"] as? String) ?? "")
        let sizeBytes = (body["responseSizeBytes"] as? Int) ?? 0
        let isFailed = (body["isFailed"] as? Bool) ?? false

        if let idx = networkEntries.firstIndex(where: { $0.id == requestID }) {
            networkEntries[idx].statusCode = statusCode
            networkEntries[idx].mimeType = mimeType
            networkEntries[idx].durationMs = durationMs
            networkEntries[idx].responseHeaders = resHeaders
            networkEntries[idx].responsePreview = preview
            networkEntries[idx].responseSizeBytes = sizeBytes
            networkEntries[idx].isFailed = isFailed
            networkEntries[idx].isComplete = true
        } else {
            appendNetworkEntry(DevToolsNetworkEntry(
                id: requestID,
                transport: transport,
                method: method,
                url: url,
                statusCode: statusCode,
                mimeType: mimeType,
                durationMs: durationMs,
                requestHeaders: reqHeaders,
                responseHeaders: resHeaders,
                responsePreview: preview,
                responseSizeBytes: sizeBytes,
                isFailed: isFailed,
                isComplete: true
            ))
        }
    }

    private func appendConsoleEntry(_ entry: DevToolsConsoleEntry) {
        consoleEntries.append(entry)
        if consoleEntries.count > Self.maxEntries {
            consoleEntries.removeFirst(consoleEntries.count - Self.maxEntries)
        }
    }

    private func appendNetworkEntry(_ entry: DevToolsNetworkEntry) {
        networkEntries.append(entry)
        if networkEntries.count > Self.maxEntries {
            networkEntries.removeFirst(networkEntries.count - Self.maxEntries)
        }
    }

    private static func parseStorageItems(_ raw: Any?, area: DevToolsStorageArea) -> [DevToolsStorageItem] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let k = item["key"] as? String else { return nil }
            let v = (item["value"] as? String) ?? ""
            return DevToolsStorageItem(area: area, key: k, value: v)
        }.sorted { $0.key < $1.key }
    }

    private static func parseElementNode(from dict: [String: Any]) -> DevToolsElementNode {
        let rectDict = dict["boundingRect"] as? [String: Any] ?? [:]
        let rect = DevToolsElementRect(
            x: rectDict["x"] as? Int ?? 0,
            y: rectDict["y"] as? Int ?? 0,
            width: rectDict["width"] as? Int ?? 0,
            height: rectDict["height"] as? Int ?? 0
        )
        return DevToolsElementNode(
            selector: (dict["selector"] as? String) ?? "",
            tagName: (dict["tagName"] as? String) ?? "element",
            idAttribute: (dict["idAttribute"] as? String) ?? "",
            classList: dict["classList"] as? [String] ?? [],
            attributes: dict["attributes"] as? [String: String] ?? [:],
            textPreview: (dict["textPreview"] as? String) ?? "",
            outerHTMLPreview: (dict["outerHTMLPreview"] as? String) ?? "",
            boundingRect: rect,
            computedStyles: dict["computedStyles"] as? [String: String] ?? [:]
        )
    }

    private static func jsStringLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let arrStr = String(data: data, encoding: .utf8),
              arrStr.count >= 2 else {
            return "\"\""
        }
        return String(arrStr.dropFirst().dropLast())
    }
}
