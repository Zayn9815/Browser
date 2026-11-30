import PrismCore
import SwiftUI
import UIKit
import WebKit

public struct GoogleSignInSheet: View {
    @Environment(PrismThemeEngine.self) private var themeEngine
    @Environment(\.dismiss) private var dismiss

    private let accountManager: GoogleAccountManager
    private let openAccountManagement: Bool
    private let onComplete: @MainActor (String) -> Void

    @State private var currentHost: String = "accounts.google.com"
    @State private var isLoading: Bool = true
    @State private var estimatedProgress: Double = 0.1
    @State private var canGoBack: Bool = false
    @State private var webViewRef: WKWebView?
    @State private var hasHandledCompletion = false

    public init(
        accountManager: GoogleAccountManager = .shared,
        openAccountManagement: Bool = false,
        onComplete: @escaping @MainActor (String) -> Void
    ) {
        self.accountManager = accountManager
        self.openAccountManagement = openAccountManagement
        self.onComplete = onComplete
    }

    private var initialURL: URL {
        if openAccountManagement {
            return URL(string: "https://myaccount.google.com/")!
        }
        return URL(string: "https://accounts.google.com/ServiceLogin?hl=en&continue=https%3A%2F%2Fmyaccount.google.com%2F")!
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isLoading {
                    ProgressView(value: max(0.08, estimatedProgress))
                        .tint(themeEngine.tokens.accent)
                }

                GoogleAuthWebView(
                    initialURL: initialURL,
                    onWebViewReady: { webView in
                        webViewRef = webView
                    },
                    onStateUpdate: { host, loading, progress, back in
                        if !host.isEmpty { currentHost = host }
                        isLoading = loading
                        estimatedProgress = progress
                        canGoBack = back
                    },
                    onSignedInDetected: { name, email in
                        guard !openAccountManagement, !hasHandledCompletion else { return }
                        hasHandledCompletion = true
                        webViewRef?.endEditing(true)
                        accountManager.recordSignedIn(displayName: name, email: email)
                        let label = email?.isEmpty == false ? email! : (name ?? "Google Account")
                        onComplete("Signed in as \(label)")
                        dismiss()
                    },
                    onWindowCloseRequested: {
                        webViewRef?.endEditing(true)
                        dismiss()
                    }
                )
            }
            .navigationTitle(openAccountManagement ? "Google Account" : "Sign in with Google")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 12) {
                        Button("Done") {
                            webViewRef?.endEditing(true)
                            Task {
                                await accountManager.refreshSessionStatus()
                            }
                            dismiss()
                        }
                        if canGoBack {
                            Button {
                                if let webView = webViewRef, webView.canGoBack {
                                    webView.goBack()
                                }
                            } label: {
                                Image(systemName: "chevron.left")
                            }
                        }
                    }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(openAccountManagement ? "Google Account" : "Sign in with Google")
                            .font(.subheadline.weight(.semibold))
                        HStack(spacing: 4) {
                            Image(systemName: "lock.fill")
                                .font(.caption2)
                                .foregroundStyle(.green)
                            Text(currentHost)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        webViewRef?.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .onDisappear {
                if let webView = webViewRef {
                    webView.endEditing(true)
                    webView.stopLoading()
                    webView.navigationDelegate = nil
                    webView.uiDelegate = nil
                }
                webViewRef = nil
            }
        }
    }
}

/// Dedicated UIViewController container so WKWebView always has a stable UIViewController
/// in its UIResponder chain when iOS presents the Keyboard Passwords / AutoFill sheet.
@MainActor
private final class GoogleAuthWebViewController: UIViewController {
    let webView: WKWebView

    init(configuration: WKWebViewConfiguration) {
        self.webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    func teardown() {
        webView.endEditing(true)
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }
}

private struct GoogleAuthWebView: UIViewControllerRepresentable {
    let initialURL: URL
    let onWebViewReady: @MainActor @Sendable (WKWebView) -> Void
    let onStateUpdate: @MainActor @Sendable (_ host: String, _ isLoading: Bool, _ progress: Double, _ canGoBack: Bool) -> Void
    let onSignedInDetected: @MainActor @Sendable (_ displayName: String?, _ email: String?) -> Void
    let onWindowCloseRequested: @MainActor @Sendable () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onStateUpdate: onStateUpdate,
            onSignedInDetected: onSignedInDetected,
            onWindowCloseRequested: onWindowCloseRequested
        )
    }

    func makeUIViewController(context: Context) -> GoogleAuthWebViewController {
        let config = WKWebViewConfiguration()
        // Share the browser's persistent data store so signing in logs into all Google services across tabs
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let controller = GoogleAuthWebViewController(configuration: config)
        let webView = controller.webView
        webView.customUserAgent = BrowserEngineDefaults.mobileUserAgent
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = true
        webView.backgroundColor = .systemBackground
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator

        context.coordinator.observe(webView)
        let readyCallback = onWebViewReady
        Task { @MainActor in
            readyCallback(webView)
        }
        webView.load(URLRequest(url: initialURL))
        return controller
    }

    func updateUIViewController(_ uiViewController: GoogleAuthWebViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: GoogleAuthWebViewController, coordinator: Coordinator) {
        coordinator.teardown()
        uiViewController.teardown()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let onStateUpdate: @MainActor (String, Bool, Double, Bool) -> Void
        let onSignedInDetected: @MainActor (String?, String?) -> Void
        let onWindowCloseRequested: @MainActor () -> Void
        private var observations: [NSKeyValueObservation] = []
        private var isTornDown = false

        init(
            onStateUpdate: @escaping @MainActor (String, Bool, Double, Bool) -> Void,
            onSignedInDetected: @escaping @MainActor (String?, String?) -> Void,
            onWindowCloseRequested: @escaping @MainActor () -> Void
        ) {
            self.onStateUpdate = onStateUpdate
            self.onSignedInDetected = onSignedInDetected
            self.onWindowCloseRequested = onWindowCloseRequested
        }

        func teardown() {
            isTornDown = true
            observations.forEach { $0.invalidate() }
            observations.removeAll()
        }

        func observe(_ webView: WKWebView) {
            observations.forEach { $0.invalidate() }
            observations = [
                webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self, weak view] in
                        guard let self, !self.isTornDown, let view else { return }
                        self.emit(view)
                    }
                },
                webView.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self, weak view] in
                        guard let self, !self.isTornDown, let view else { return }
                        self.emit(view)
                    }
                },
                webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self, weak view] in
                        guard let self, !self.isTornDown, let view else { return }
                        self.emit(view)
                    }
                },
                webView.observe(\.canGoBack, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self, weak view] in
                        guard let self, !self.isTornDown, let view else { return }
                        self.emit(view)
                    }
                },
            ]
        }

        private func emit(_ webView: WKWebView) {
            guard !isTornDown else { return }
            onStateUpdate(
                webView.url?.host ?? "",
                webView.isLoading,
                webView.estimatedProgress,
                webView.canGoBack
            )
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !isTornDown else { return }
            emit(webView)
            guard let host = webView.url?.host?.lowercased() else { return }
            let reachedGoogleAccount = host == "myaccount.google.com"
                || (host == "www.google.com" && (webView.url?.path ?? "").isEmpty)
            guard reachedGoogleAccount else { return }

            Task { @MainActor [weak self, weak webView] in
                guard let self, !self.isTornDown, let webView else { return }
                let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
                guard !self.isTornDown else { return }
                let hasAuthCookie = cookies.contains { cookie in
                    let dom = cookie.domain.lowercased()
                    return (dom == "google.com" || dom.hasSuffix(".google.com"))
                        && (cookie.name == "SID" || cookie.name == "__Secure-1PSID" || cookie.name == "SAPISID")
                        && !cookie.value.isEmpty
                }
                guard hasAuthCookie else { return }

                // Best-effort extraction of signed-in account name and email from myaccount.google.com
                let extractJS = """
                (() => {
                    try {
                        const text = document.body ? document.body.innerText : '';
                        const emailMatch = text.match(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}/);
                        const email = emailMatch ? emailMatch[0] : '';
                        let name = '';
                        const h1 = document.querySelector('h1');
                        if (h1 && h1.textContent) {
                            name = h1.textContent.replace(/^Welcome,\\s*/i, '').trim();
                        }
                        return JSON.stringify({ name, email });
                    } catch (_) {
                        return JSON.stringify({ name: '', email: '' });
                    }
                })();
                """

                var extractedName: String?
                var extractedEmail: String?
                if let raw = try? await webView.evaluateJavaScript(extractJS) as? String,
                   let data = raw.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
                    let n = obj["name"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let e = obj["email"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    extractedName = n.isEmpty ? nil : n
                    extractedEmail = e.isEmpty ? nil : e
                }

                guard !self.isTornDown else { return }
                self.onSignedInDetected(extractedName, extractedEmail)
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard !isTornDown else { return }
            if webView.url != nil {
                webView.reload()
            }
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            guard !isTornDown else { return nil }
            if let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }

        func webViewDidClose(_ webView: WKWebView) {
            guard !isTornDown else { return }
            onWindowCloseRequested()
        }
    }
}
