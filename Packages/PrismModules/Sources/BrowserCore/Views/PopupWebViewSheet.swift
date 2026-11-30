import SwiftUI
import UIKit
import WebKit

@MainActor
public final class PopupWebViewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    private weak var webView: WKWebView?
    private let onClose: @MainActor (WKWebView) -> Void
    private var didClose = false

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
        didClose = true
        guard let webView else { return }
        webView.endEditing(true)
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
        guard !didClose else { return .cancel }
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
        guard !didClose else { return nil }
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    public func webViewDidClose(_ webView: WKWebView) {
        guard !didClose else { return }
        didClose = true
        webView.endEditing(true)
        onClose(webView)
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard !didClose else { return }
        if webView.url != nil {
            webView.reload()
        }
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
        webView.endEditing(true)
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
                        session.webView.endEditing(true)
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
                        if session.webView.canGoBack {
                            session.webView.goBack()
                        }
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

/// Dedicated UIViewController host so popup WKWebViews always have a stable UIViewController
/// presenter in the UIResponder chain for iOS Keyboard Passwords / AutoFill sheets.
@MainActor
private final class PopupWebViewContainerController: UIViewController {
    private weak var hostedWebView: WKWebView?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
    }

    func attach(_ webView: WKWebView) {
        if hostedWebView === webView && webView.superview === view {
            return
        }
        detachWebView()
        if webView.superview != nil {
            webView.removeFromSuperview()
        }
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        hostedWebView = webView
    }

    func detachWebView() {
        guard let webView = hostedWebView else { return }
        webView.endEditing(true)
        if webView.superview === view {
            webView.removeFromSuperview()
        }
        hostedWebView = nil
    }
}

private struct PopupWKWebViewHost: UIViewControllerRepresentable {
    let webView: WKWebView
    let onStateChanged: @MainActor (PopupWebViewSnapshot) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onStateChanged: onStateChanged)
    }

    func makeUIViewController(context: Context) -> PopupWebViewContainerController {
        let controller = PopupWebViewContainerController()
        controller.loadViewIfNeeded()
        controller.attach(webView)
        context.coordinator.observe(webView)
        return controller
    }

    func updateUIViewController(_ uiViewController: PopupWebViewContainerController, context: Context) {
        uiViewController.attach(webView)
        context.coordinator.observeIfNeeded(webView)
    }

    static func dismantleUIViewController(_ uiViewController: PopupWebViewContainerController, coordinator: Coordinator) {
        coordinator.teardown()
        uiViewController.detachWebView()
    }

    @MainActor
    final class Coordinator {
        let onStateChanged: @MainActor (PopupWebViewSnapshot) -> Void
        private weak var observedWebView: WKWebView?
        private var observations: [NSKeyValueObservation] = []
        private var isTornDown = false

        init(onStateChanged: @escaping @MainActor (PopupWebViewSnapshot) -> Void) {
            self.onStateChanged = onStateChanged
        }

        func teardown() {
            isTornDown = true
            observations.forEach { $0.invalidate() }
            observations.removeAll()
            observedWebView = nil
        }

        func observeIfNeeded(_ webView: WKWebView) {
            guard !isTornDown else { return }
            if observedWebView !== webView {
                observe(webView)
            }
        }

        func observe(_ webView: WKWebView) {
            guard !isTornDown else { return }
            observations.forEach { $0.invalidate() }
            observations.removeAll()
            observedWebView = webView
            emitSnapshot(from: webView)

            let emit: @Sendable (WKWebView) -> Void = { [weak self] view in
                Task { @MainActor [weak self, weak view] in
                    guard let self, !self.isTornDown, let view else { return }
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
            guard !isTornDown else { return }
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
