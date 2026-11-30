import Foundation
import ParallelDownloader
import UIKit
import WebKit

@MainActor
final class SingleShotContinuationBox<T: Sendable> {
    nonisolated(unsafe) private var continuation: CheckedContinuation<T, Never>?
    private let defaultValue: T

    init(continuation: CheckedContinuation<T, Never>, defaultValue: T) {
        self.continuation = continuation
        self.defaultValue = defaultValue
    }

    func resume(with value: T) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: value)
    }

    func cancel() {
        resume(with: defaultValue)
    }

    deinit {
        if let continuation {
            continuation.resume(returning: defaultValue)
        }
    }
}

private struct HTTPAuthCredentials: Sendable {
    let username: String?
    let password: String?
}

public enum BrowserDialogRequest: Identifiable {
    case jsAlert(id: UUID, host: String, message: String, onDismiss: @MainActor () -> Void)
    case jsConfirm(id: UUID, host: String, message: String, onDecision: @MainActor (Bool) -> Void)
    case jsPrompt(id: UUID, host: String, prompt: String, defaultText: String, onSubmit: @MainActor (String?) -> Void)
    case httpAuth(id: UUID, host: String, realm: String, onSubmit: @MainActor (String?, String?) -> Void)

    public var id: UUID {
        switch self {
        case .jsAlert(let id, _, _, _): return id
        case .jsConfirm(let id, _, _, _): return id
        case .jsPrompt(let id, _, _, _, _): return id
        case .httpAuth(let id, _, _, _): return id
        }
    }

    @MainActor
    public func cancel() {
        switch self {
        case .jsAlert(_, _, _, let onDismiss):
            onDismiss()
        case .jsConfirm(_, _, _, let onDecision):
            onDecision(false)
        case .jsPrompt(_, _, _, _, let onSubmit):
            onSubmit(nil)
        case .httpAuth(_, _, _, let onSubmit):
            onSubmit(nil, nil)
        }
    }
}

@MainActor
public protocol WebViewNavigationEventDelegate: AnyObject {
    var currentSettingsSnapshot: BrowserSettingsSnapshot { get }
    func navigationDidStartLoad(tabID: UUID, url: URL?)
    func navigationDidCommit(tabID: UUID, url: URL?, title: String?)
    func navigationDidFinish(tabID: UUID, url: URL?, title: String?)
    func navigationDidFail(tabID: UUID, error: Error)
    func navigationDidRequestNewTab(url: URL, isIncognito: Bool)
    func navigationDidRequestPopup(_ session: BrowserPopupSession)
    func navigationDidClosePopup(webView: WKWebView)
    func navigationDidBlockPopup(tabID: UUID)
    func navigationDidRequestDialog(_ dialog: BrowserDialogRequest)
    func navigationDidInterceptDownload(
        tabID: UUID,
        url: URL,
        suggestedFilename: String?,
        mimeType: String?,
        sessionContext: BrowserSessionContext
    )
    func navigationDidRecoverFromContentProcessTermination(tabID: UUID)
}

@MainActor
public final class WebViewNavigationCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    private struct PendingDownloadMetadata {
        weak var webView: WKWebView?
        let suggestedFilename: String?
        let mimeType: String?
    }

    private let tabID: UUID
    private let isIncognito: Bool
    private weak var eventDelegate: (any WebViewNavigationEventDelegate)?
    private weak var trackedWebView: WKWebView?

    private var pendingDownloadMetadata: [ObjectIdentifier: PendingDownloadMetadata] = [:]
    private var handedOffDownloads: Set<ObjectIdentifier> = []
    private var pendingDialogCancels: [UUID: @MainActor () -> Void] = [:]
    private var crashTimestamps: [Date] = []
    private var upgradedHTTPRequests: [String: URL] = [:]
    private var httpsFallbackHosts: Set<String> = []

    public init(
        tabID: UUID,
        isIncognito: Bool,
        eventDelegate: any WebViewNavigationEventDelegate
    ) {
        self.tabID = tabID
        self.isIncognito = isIncognito
        self.eventDelegate = eventDelegate
        super.init()
    }

    public func attach(to webView: WKWebView) {
        trackedWebView = webView
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    public func cancelPendingDialogs() {
        let cancels = pendingDialogCancels
        pendingDialogCancels.removeAll()
        for cancel in cancels.values {
            cancel()
        }
    }

    private static func isBlankURL(_ url: URL?) -> Bool {
        guard let url else { return true }
        let normalized = url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty
            || normalized == "about:blank"
            || normalized.hasPrefix("about:blank#")
            || normalized.hasPrefix("about:blank?")
    }

    // MARK: - WKNavigationDelegate

    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else {
            return .allow
        }

        let settings = eventDelegate?.currentSettingsSnapshot ?? BrowserSettingsSnapshot()
        let scheme = url.scheme?.lowercased() ?? ""
        if ["tel", "mailto", "sms", "facetime"].contains(scheme) {
            if settings.openExternalAppLinks {
                await UIApplication.shared.open(url)
            }
            return .cancel
        }

        if navigationAction.shouldPerformDownload {
            return .download
        }

        // Main-frame privacy & security URL transformations (tracking param stripping + HTTPS-Only upgrade).
        // Never rewrite back/forward or reload navigations so goBack() / swipe-back preserves history cleanly.
        let isBackForwardOrReload = navigationAction.navigationType == .backForward
            || navigationAction.navigationType == .reload
        if !isBackForwardOrReload,
           navigationAction.targetFrame?.isMainFrame == true,
           ["http", "https"].contains(scheme),
           (navigationAction.request.httpMethod ?? "GET").uppercased() == "GET" {
            var transformed = url
            if settings.stripTrackingParameters {
                transformed = URLTrackingSanitizer.sanitize(transformed)
            }
            let host = (transformed.host ?? "").lowercased()
            if settings.httpsOnlyEnabled && transformed.scheme?.lowercased() == "http" && !httpsFallbackHosts.contains(host) {
                let upgraded = URLTrackingSanitizer.upgradeToHTTPSIfNeeded(transformed, enabled: true)
                if upgraded != transformed {
                    if upgradedHTTPRequests.count >= 64 {
                        upgradedHTTPRequests.removeAll(keepingCapacity: true)
                    }
                    upgradedHTTPRequests[upgraded.absoluteString] = transformed
                    transformed = upgraded
                }
            }
            if transformed != url {
                var newRequest = navigationAction.request
                newRequest.url = transformed
                // Defer load to the next MainActor turn to avoid re-entrant navigation mutation inside decidePolicyFor.
                Task { @MainActor [weak webView] in
                    webView?.load(newRequest)
                }
                return .cancel
            }
        }

        // Allow OAuth/auth popups and about:blank popups through so createWebViewWith preserves window.opener
        if navigationAction.targetFrame == nil {
            if Self.isLikelyAuthPopup(url: url) || Self.isBlankURL(url) {
                return .allow
            }
            if ["http", "https"].contains(scheme) {
                if settings.blockPopups && navigationAction.navigationType == .other {
                    eventDelegate?.navigationDidBlockPopup(tabID: tabID)
                    return .cancel
                }
                eventDelegate?.navigationDidRequestNewTab(url: url, isIncognito: isIncognito)
                return .cancel
            }
        }

        return .allow
    }

    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        if let httpResponse = navigationResponse.response as? HTTPURLResponse {
            let disposition = (httpResponse.value(forHTTPHeaderField: "Content-Disposition") ?? "").lowercased()
            if disposition.contains("attachment") {
                return .download
            }
        }

        if !navigationResponse.canShowMIMEType {
            return .download
        }

        let mime = (navigationResponse.response.mimeType ?? "").lowercased()
        let downloadableMIMEs = [
            "application/octet-stream",
            "application/zip",
            "application/x-rar-compressed",
            "application/x-7z-compressed",
            "application/gzip",
            "application/x-tar",
            "application/vnd.android.package-archive",
            "application/x-apple-diskimage",
        ]
        if downloadableMIMEs.contains(mime) {
            return .download
        }

        return .allow
    }

    public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        // Ignore about:blank so Start Page transitions do not rebuild user scripts or flash loading state.
        if Self.isBlankURL(webView.url) { return }
        eventDelegate?.navigationDidStartLoad(tabID: tabID, url: webView.url)
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if Self.isBlankURL(webView.url) { return }
        if let current = webView.url?.absoluteString {
            upgradedHTTPRequests.removeValue(forKey: current)
        }
        eventDelegate?.navigationDidCommit(tabID: tabID, url: webView.url, title: webView.title)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if Self.isBlankURL(webView.url) {
            // Clear loading state without overwriting Start Page urlString with "about:blank" or recording history.
            eventDelegate?.navigationDidFinish(tabID: tabID, url: nil, title: nil)
            return
        }
        eventDelegate?.navigationDidFinish(tabID: tabID, url: webView.url, title: webView.title)
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled || (nsError.domain == "WebKitErrorDomain" && nsError.code == 102) {
            return
        }
        eventDelegate?.navigationDidFail(tabID: tabID, error: error)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        // WebKit emits error code 102 ("Frame load interrupted") when handing off to WKDownload
        if nsError.code == NSURLErrorCancelled || (nsError.domain == "WebKitErrorDomain" && nsError.code == 102) {
            return
        }

        // Graceful HTTP fallback if an automatic HTTPS-Only upgrade failed TLS/connection
        if let failingURL = (nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView.url,
           let originalHTTP = upgradedHTTPRequests.removeValue(forKey: failingURL.absoluteString) {
            if let host = originalHTTP.host?.lowercased() {
                httpsFallbackHosts.insert(host)
            }
            webView.load(URLRequest(url: originalHTTP))
            return
        }

        eventDelegate?.navigationDidFail(tabID: tabID, error: error)
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard !Self.isBlankURL(webView.url) else { return }
        let now = Date.now
        crashTimestamps = crashTimestamps.filter { now.timeIntervalSince($0) < 10.0 }
        guard crashTimestamps.count < 2 else { return }
        crashTimestamps.append(now)
        webView.reload()
        eventDelegate?.navigationDidRecoverFromContentProcessTermination(tabID: tabID)
    }

    public func webView(
        _ webView: WKWebView,
        didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let method = challenge.protectionSpace.authenticationMethod
        guard method == NSURLAuthenticationMethodHTTPBasic || method == NSURLAuthenticationMethodHTTPDigest else {
            return (.performDefaultHandling, nil)
        }

        let host = challenge.protectionSpace.host
        let realm = challenge.protectionSpace.realm ?? host
        let dialogID = UUID()
        let credentials: HTTPAuthCredentials = await withCheckedContinuation { continuation in
            let box = SingleShotContinuationBox(
                continuation: continuation,
                defaultValue: HTTPAuthCredentials(username: nil, password: nil)
            )
            pendingDialogCancels[dialogID] = {
                box.cancel()
            }
            let dialog = BrowserDialogRequest.httpAuth(id: dialogID, host: host, realm: realm) { [weak self] user, pass in
                self?.pendingDialogCancels.removeValue(forKey: dialogID)
                box.resume(with: HTTPAuthCredentials(username: user, password: pass))
            }
            if let eventDelegate {
                eventDelegate.navigationDidRequestDialog(dialog)
            } else {
                pendingDialogCancels.removeValue(forKey: dialogID)
                box.cancel()
            }
        }

        if let user = credentials.username, let pass = credentials.password {
            return (.useCredential, URLCredential(user: user, password: pass, persistence: .forSession))
        }
        return (.cancelAuthenticationChallenge, nil)
    }

    // MARK: - WKDownloadDelegate Handoff to ParallelDownloader

    public func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
        pendingDownloadMetadata[ObjectIdentifier(download)] = PendingDownloadMetadata(
            webView: webView,
            suggestedFilename: nil,
            mimeType: nil
        )
    }

    public func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
        let suggested = navigationResponse.response.suggestedFilename
        let mime = navigationResponse.response.mimeType
        pendingDownloadMetadata[ObjectIdentifier(download)] = PendingDownloadMetadata(
            webView: webView,
            suggestedFilename: suggested,
            mimeType: mime
        )
    }

    public func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String
    ) async -> URL? {
        let key = ObjectIdentifier(download)
        let metadata = pendingDownloadMetadata.removeValue(forKey: key)
        guard handedOffDownloads.insert(key).inserted else {
            return nil
        }

        if let webView = metadata?.webView ?? trackedWebView {
            let resolvedFilename = suggestedFilename.isEmpty ? metadata?.suggestedFilename : suggestedFilename
            let resolvedMime = response.mimeType ?? metadata?.mimeType
            handoffDownloadToParallelEngine(
                download,
                webView: webView,
                suggestedFilename: resolvedFilename,
                mimeType: resolvedMime
            )
        }
        return nil
    }

    public func downloadDidFinish(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        pendingDownloadMetadata.removeValue(forKey: key)
        handedOffDownloads.remove(key)
    }

    public func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let key = ObjectIdentifier(download)
        pendingDownloadMetadata.removeValue(forKey: key)
        handedOffDownloads.remove(key)
    }

    private func handoffDownloadToParallelEngine(
        _ download: WKDownload,
        webView: WKWebView,
        suggestedFilename: String?,
        mimeType: String?
    ) {
        guard let targetURL = download.originalRequest?.url else {
            return
        }

        let pageURL = webView.url
        let userAgent = webView.customUserAgent ?? BrowserEngineDefaults.mobileUserAgent
        let origin: String? = {
            guard let pageURL, let scheme = pageURL.scheme, let host = pageURL.host else { return nil }
            if let port = pageURL.port {
                return "\(scheme)://\(host):\(port)"
            }
            return "\(scheme)://\(host)"
        }()

        Task { @MainActor [weak self, weak webView] in
            guard let self, let webView else { return }
            let rawCookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
            let matchingCookies = rawCookies
                .map(BrowserCookieSnapshot.init(httpCookie:))
                .filter { $0.matches(url: targetURL) }

            let context = BrowserSessionContext(
                cookies: matchingCookies,
                userAgent: userAgent,
                pageReferer: pageURL,
                origin: origin,
                mimeType: mimeType,
                suggestedFilename: suggestedFilename,
                isIncognito: self.isIncognito
            )

            self.eventDelegate?.navigationDidInterceptDownload(
                tabID: self.tabID,
                url: targetURL,
                suggestedFilename: suggestedFilename,
                mimeType: mimeType,
                sessionContext: context
            )
        }
    }

    // MARK: - WKUIDelegate

    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let eventDelegate else { return nil }
        let settings = eventDelegate.currentSettingsSnapshot
        let url = navigationAction.request.url
        let isAuthFlow = Self.isLikelyAuthPopup(url: url)
        let hasExplicitPopupDimensions = (windowFeatures.width != nil || windowFeatures.height != nil)

        // Preserve window.opener for OAuth ("Sign in with Google", Apple, GitHub, Firebase) popups
        if isAuthFlow || (hasExplicitPopupDimensions && Self.isBlankURL(url)) {
            let popupWebView = WKWebView(frame: .zero, configuration: configuration)
            popupWebView.customUserAgent = webView.customUserAgent ?? BrowserEngineDefaults.mobileUserAgent
            popupWebView.allowsBackForwardNavigationGestures = true
            popupWebView.isOpaque = true
            popupWebView.backgroundColor = .systemBackground
            let popupCoordinator = PopupWebViewCoordinator(webView: popupWebView) { [weak eventDelegate] closedWebView in
                eventDelegate?.navigationDidClosePopup(webView: closedWebView)
            }
            eventDelegate.navigationDidRequestPopup(
                BrowserPopupSession(webView: popupWebView, coordinator: popupCoordinator)
            )
            return popupWebView
        }

        if settings.blockPopups && navigationAction.navigationType == .other {
            eventDelegate.navigationDidBlockPopup(tabID: tabID)
            return nil
        }

        if let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) {
            eventDelegate.navigationDidRequestNewTab(url: url, isIncognito: isIncognito)
        }
        return nil
    }

    public func webViewDidClose(_ webView: WKWebView) {
        eventDelegate?.navigationDidClosePopup(webView: webView)
    }

    private static func isLikelyAuthPopup(url: URL?) -> Bool {
        guard let url else { return false }
        let host = (url.host ?? "").lowercased()
        let full = url.absoluteString.lowercased()
        let authHosts = [
            "accounts.google.com",
            "accounts.youtube.com",
            "appleid.apple.com",
            "login.microsoftonline.com",
            "login.live.com",
            "github.com",
            "discord.com",
            "twitter.com",
            "x.com",
            "facebook.com",
        ]
        if authHosts.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) {
            if host.contains("accounts.google.") || host.contains("appleid.apple.") || host.contains("login.microsoftonline.") {
                return true
            }
            if full.contains("oauth") || full.contains("login") || full.contains("signin") || full.contains("authorize") {
                return true
            }
        }
        return full.contains("/oauth") || full.contains("oauth2") || full.contains("openid")
    }

    public func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async {
        let host = frame.securityOrigin.host.isEmpty ? (webView.url?.host ?? "Page") : frame.securityOrigin.host
        let dialogID = UUID()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let box = SingleShotContinuationBox(continuation: continuation, defaultValue: ())
            pendingDialogCancels[dialogID] = {
                box.cancel()
            }
            let dialog = BrowserDialogRequest.jsAlert(id: dialogID, host: host, message: message) { [weak self] in
                self?.pendingDialogCancels.removeValue(forKey: dialogID)
                box.resume(with: ())
            }
            if let eventDelegate {
                eventDelegate.navigationDidRequestDialog(dialog)
            } else {
                pendingDialogCancels.removeValue(forKey: dialogID)
                box.cancel()
            }
        }
    }

    public func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        let host = frame.securityOrigin.host.isEmpty ? (webView.url?.host ?? "Page") : frame.securityOrigin.host
        let dialogID = UUID()
        return await withCheckedContinuation { continuation in
            let box = SingleShotContinuationBox(continuation: continuation, defaultValue: false)
            pendingDialogCancels[dialogID] = {
                box.cancel()
            }
            let dialog = BrowserDialogRequest.jsConfirm(id: dialogID, host: host, message: message) { [weak self] confirmed in
                self?.pendingDialogCancels.removeValue(forKey: dialogID)
                box.resume(with: confirmed)
            }
            if let eventDelegate {
                eventDelegate.navigationDidRequestDialog(dialog)
            } else {
                pendingDialogCancels.removeValue(forKey: dialogID)
                box.cancel()
            }
        }
    }

    public func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        let host = frame.securityOrigin.host.isEmpty ? (webView.url?.host ?? "Page") : frame.securityOrigin.host
        let dialogID = UUID()
        return await withCheckedContinuation { continuation in
            let box = SingleShotContinuationBox<String?>(continuation: continuation, defaultValue: nil)
            pendingDialogCancels[dialogID] = {
                box.cancel()
            }
            let dialog = BrowserDialogRequest.jsPrompt(
                id: dialogID,
                host: host,
                prompt: prompt,
                defaultText: defaultText ?? ""
            ) { [weak self] result in
                self?.pendingDialogCancels.removeValue(forKey: dialogID)
                box.resume(with: result)
            }
            if let eventDelegate {
                eventDelegate.navigationDidRequestDialog(dialog)
            } else {
                pendingDialogCancels.removeValue(forKey: dialogID)
                box.cancel()
            }
        }
    }
}
