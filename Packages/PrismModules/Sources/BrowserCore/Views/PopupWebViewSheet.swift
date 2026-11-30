import SwiftUI
import UIKit
import WebKit

@MainActor
public final class PopupWebViewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    private weak var webView: WKWebView?
    private let onClose: @MainActor (WKWebView) -> Void

    public init(
        webView: WKWebView,
        onClose: @escaping @MainActor (WKWebView) -> Void
    ) {
        self.webView = webView
        self.onClose = onClose
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    public func teardown() {
        guard let webView else { return }
        webView.stopLoading()
        if webView.navigationDelegate === self {
            webView.navigationDelegate = nil
        }
        if webView.uiDelegate === self {
            webView.uiDelegate = nil
        }
        self.webView = nil
    }

    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else {
            return .allow
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if ["tel", "mailto", "sms", "facetime"].contains(scheme) {
            await UIApplication.shared.open(url)
            return .cancel
        }
        return .allow
    }

    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    public func webViewDidClose(_ webView: WKWebView) {
        onClose(webView)
    }
}

public struct BrowserPopupSession: Identifiable {
    public let id: UUID
    public let webView: WKWebView
    public let coordinator: PopupWebViewCoordinator?

    public init(
        id: UUID = UUID(),
        webView: WKWebView,
        coordinator: PopupWebViewCoordinator? = nil
    ) {
        self.id = id
        self.webView = webView
        self.coordinator = coordinator
    }

    @MainActor
    public func teardown() {
        coordinator?.teardown()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }
}

public struct PopupWebViewSheet: View {
    public let session: BrowserPopupSession
    public let onDismiss: @MainActor () -> Void

    @State private var hostTitle: String = "Sign In"

    public init(
        session: BrowserPopupSession,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        self.session = session
        self.onDismiss = onDismiss
    }

    public var body: some View {
        NavigationStack {
            PopupWKWebViewHost(webView: session.webView) { host in
                if !host.isEmpty {
                    hostTitle = host
                }
            }
            .navigationTitle(hostTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        session.teardown()
                        onDismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        session.webView.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .onDisappear {
                session.teardown()
            }
        }
    }
}

private struct PopupWKWebViewHost: UIViewRepresentable {
    let webView: WKWebView
    let onHostChanged: @MainActor (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onHostChanged: onHostChanged)
    }

    func makeUIView(context: Context) -> WKWebView {
        context.coordinator.observe(webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator {
        let onHostChanged: @MainActor (String) -> Void
        private var urlObservation: NSKeyValueObservation?

        init(onHostChanged: @escaping @MainActor (String) -> Void) {
            self.onHostChanged = onHostChanged
        }

        func observe(_ webView: WKWebView) {
            if let host = webView.url?.host {
                Task { @MainActor [weak self] in
                    self?.onHostChanged(host)
                }
            }
            urlObservation = webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                Task { @MainActor [weak self, weak view] in
                    guard let self, let host = view?.url?.host else { return }
                    self.onHostChanged(host)
                }
            }
        }
    }
}
