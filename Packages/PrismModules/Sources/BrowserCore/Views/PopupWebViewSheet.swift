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

private struct PopupWebViewSnapshot: Sendable {
    let host: String
    let isSecure: Bool
    let isLoading: Bool
    let estimatedProgress: Double
    let canGoBack: Bool
}

public struct PopupWebViewSheet: View {
    public let session: BrowserPopupSession
    public let onDismiss: @MainActor () -> Void

    @State private var hostTitle: String = "Sign In"
    @State private var isSecure: Bool = true
    @State private var isLoading: Bool = false
    @State private var estimatedProgress: Double = 0
    @State private var canGoBack: Bool = false

    public init(
        session: BrowserPopupSession,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        self.session = session
        self.onDismiss = onDismiss
    }

    public var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                PopupWKWebViewHost(webView: session.webView) { snapshot in
                    if !snapshot.host.isEmpty {
                        hostTitle = snapshot.host
                    }
                    isSecure = snapshot.isSecure
                    isLoading = snapshot.isLoading
                    estimatedProgress = snapshot.estimatedProgress
                    canGoBack = snapshot.canGoBack
                }
                .ignoresSafeArea(edges: .bottom)

                if isLoading {
                    GeometryReader { geo in
                        Rectangle()
                            .fill(Color.accentColor)
                            .frame(
                                width: max(12, geo.size.width * CGFloat(max(0.05, min(1.0, estimatedProgress)))),
                                height: 2
                            )
                            .animation(.easeOut(duration: 0.15), value: estimatedProgress)
                    }
                    .frame(height: 2)
                    .allowsHitTesting(false)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        session.teardown()
                        onDismiss()
                    }
                }

                ToolbarItem(placement: .principal) {
                    HStack(spacing: 5) {
                        Image(systemName: isSecure ? "lock.fill" : "exclamationmark.triangle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(isSecure ? Color.secondary : Color.orange)
                        Text(hostTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        session.webView.goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(!canGoBack)
                    .accessibilityLabel("Back")

                    Button {
                        if isLoading {
                            session.webView.stopLoading()
                        } else {
                            session.webView.reload()
                        }
                    } label: {
                        Image(systemName: isLoading ? "xmark" : "arrow.clockwise")
                    }
                    .accessibilityLabel(isLoading ? "Stop Loading" : "Reload")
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
    let onStateChanged: @MainActor (PopupWebViewSnapshot) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onStateChanged: onStateChanged)
    }

    func makeUIView(context: Context) -> WKWebView {
        context.coordinator.observe(webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator {
        let onStateChanged: @MainActor (PopupWebViewSnapshot) -> Void
        private var observations: [NSKeyValueObservation] = []

        init(onStateChanged: @escaping @MainActor (PopupWebViewSnapshot) -> Void) {
            self.onStateChanged = onStateChanged
        }

        func observe(_ webView: WKWebView) {
            observations.removeAll()
            emitSnapshot(from: webView)

            let emit: @Sendable (WKWebView) -> Void = { [weak self] view in
                Task { @MainActor [weak self, weak view] in
                    guard let self, let view else { return }
                    self.emitSnapshot(from: view)
                }
            }

            observations = [
                webView.observe(\.url, options: [.new]) { view, _ in emit(view) },
                webView.observe(\.hasOnlySecureContent, options: [.new]) { view, _ in emit(view) },
                webView.observe(\.isLoading, options: [.new]) { view, _ in emit(view) },
                webView.observe(\.estimatedProgress, options: [.new]) { view, _ in emit(view) },
                webView.observe(\.canGoBack, options: [.new]) { view, _ in emit(view) },
            ]
        }

        private func emitSnapshot(from webView: WKWebView) {
            let url = webView.url
            let host = url?.host ?? ""
            let isSecure = webView.hasOnlySecureContent || (url?.scheme?.lowercased() == "https")
            let snapshot = PopupWebViewSnapshot(
                host: host,
                isSecure: url == nil ? true : isSecure,
                isLoading: webView.isLoading,
                estimatedProgress: webView.estimatedProgress,
                canGoBack: webView.canGoBack
            )
            onStateChanged(snapshot)
        }
    }
}
