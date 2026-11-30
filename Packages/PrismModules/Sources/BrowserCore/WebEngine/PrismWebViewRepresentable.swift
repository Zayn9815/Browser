import SwiftUI
import UIKit
import WebKit

public struct PrismWebViewRepresentable: UIViewControllerRepresentable {
    public let webView: WKWebView
    public let onStateChanged: @MainActor (WebViewObservableUpdate) -> Void
    public let onScrollDirectionChanged: @MainActor (_ isScrollingDown: Bool) -> Void

    public init(
        webView: WKWebView,
        onStateChanged: @escaping @MainActor (WebViewObservableUpdate) -> Void,
        onScrollDirectionChanged: @escaping @MainActor (_ isScrollingDown: Bool) -> Void
    ) {
        self.webView = webView
        self.onStateChanged = onStateChanged
        self.onScrollDirectionChanged = onScrollDirectionChanged
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(
            onStateChanged: onStateChanged,
            onScrollDirectionChanged: onScrollDirectionChanged
        )
    }

    public func makeUIViewController(context: Context) -> WebViewHostViewController {
        let controller = WebViewHostViewController()
        context.coordinator.bind(webView: webView, into: controller)
        return controller
    }

    public func updateUIViewController(_ uiViewController: WebViewHostViewController, context: Context) {
        context.coordinator.onStateChanged = onStateChanged
        context.coordinator.onScrollDirectionChanged = onScrollDirectionChanged
        if context.coordinator.boundWebView !== webView {
            context.coordinator.bind(webView: webView, into: uiViewController)
        } else if uiViewController.hostedWebView !== webView || webView.superview !== uiViewController.view {
            uiViewController.attach(webView: webView)
        }
    }

    public static func dismantleUIViewController(_ uiViewController: WebViewHostViewController, coordinator: Coordinator) {
        coordinator.unbind()
        uiViewController.detachHostedWebView()
    }

    /// Dedicated UIViewController host so WebKit (`WKContentView`) always has a stable,
    /// non-ephemeral presenter in the responder chain for Keyboard AutoFill / Passwords,
    /// Face ID sheets, `<select>` pickers, and system panels.
    public final class WebViewHostViewController: UIViewController {
        public private(set) weak var hostedWebView: WKWebView?

        public override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = UIColor(red: 10.0 / 255.0, green: 10.0 / 255.0, blue: 15.0 / 255.0, alpha: 1.0)
            if let hostedWebView, hostedWebView.superview !== view {
                embed(hostedWebView)
            }
        }

        public override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            if let hostedWebView, hostedWebView.superview === view, hostedWebView.frame != view.bounds {
                hostedWebView.frame = view.bounds
            }
        }

        public func attach(webView: WKWebView) {
            loadViewIfNeeded()

            // Never remove/re-add a WKWebView that is already hosted in this controller's view;
            // reparenting resigns first responder and crashes iOS Keyboard Passwords / AutoFill sheets.
            if hostedWebView === webView, webView.superview === view {
                if webView.frame != view.bounds {
                    webView.frame = view.bounds
                }
                return
            }

            if let previous = hostedWebView, previous !== webView, previous.superview === view {
                previous.endEditing(true)
                previous.removeFromSuperview()
            }

            hostedWebView = webView
            embed(webView)
        }

        public func detachHostedWebView() {
            if presentedViewController != nil {
                dismiss(animated: false)
            }
            if let hostedWebView, hostedWebView.superview === view {
                hostedWebView.endEditing(true)
                hostedWebView.removeFromSuperview()
            }
            hostedWebView = nil
        }

        private func embed(_ webView: WKWebView) {
            if webView.superview !== view {
                webView.removeFromSuperview()
                webView.translatesAutoresizingMaskIntoConstraints = true
                webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                webView.frame = view.bounds
                view.addSubview(webView)
            } else if webView.frame != view.bounds {
                webView.frame = view.bounds
            }
        }
    }

    @MainActor
    public final class Coordinator: NSObject, UIScrollViewDelegate {
        public var onStateChanged: @MainActor (WebViewObservableUpdate) -> Void
        public var onScrollDirectionChanged: @MainActor (_ isScrollingDown: Bool) -> Void
        public private(set) weak var boundWebView: WKWebView?

        nonisolated(unsafe) private var observations: [NSKeyValueObservation] = []
        nonisolated(unsafe) private var pendingSnapshotTask: Task<Void, Never>?

        private var lastScrollOffsetY: CGFloat = 0
        private var lastEmittedMinimized: Bool?
        private var lastEmittedSnapshot: WebViewObservableUpdate?
        private var lastProgressEmitUptime: TimeInterval = 0

        public init(
            onStateChanged: @escaping @MainActor (WebViewObservableUpdate) -> Void,
            onScrollDirectionChanged: @escaping @MainActor (_ isScrollingDown: Bool) -> Void
        ) {
            self.onStateChanged = onStateChanged
            self.onScrollDirectionChanged = onScrollDirectionChanged
        }

        deinit {
            pendingSnapshotTask?.cancel()
            pendingSnapshotTask = nil
            for observation in observations {
                observation.invalidate()
            }
            observations.removeAll()
        }

        public func bind(webView: WKWebView, into controller: WebViewHostViewController) {
            unbind()

            controller.attach(webView: webView)
            boundWebView = webView
            lastScrollOffsetY = webView.scrollView.contentOffset.y
            lastEmittedMinimized = nil
            lastProgressEmitUptime = 0
            webView.scrollView.delegate = self

            observations = [
                webView.observe(\.title, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self, weak view] in
                        guard let self, let view, self.boundWebView === view else { return }
                        self.scheduleSnapshot(from: view)
                    }
                },
                webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self, weak view] in
                        guard let self, let view, self.boundWebView === view else { return }
                        self.scheduleSnapshot(from: view)
                    }
                },
                webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self, weak view] in
                        guard let self, let view, self.boundWebView === view else { return }
                        self.scheduleSnapshot(from: view)
                    }
                },
                webView.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self, weak view] in
                        guard let self, let view, self.boundWebView === view else { return }
                        self.scheduleSnapshot(from: view)
                    }
                },
                webView.observe(\.canGoBack, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self, weak view] in
                        guard let self, let view, self.boundWebView === view else { return }
                        self.scheduleSnapshot(from: view)
                    }
                },
                webView.observe(\.canGoForward, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self, weak view] in
                        guard let self, let view, self.boundWebView === view else { return }
                        self.scheduleSnapshot(from: view)
                    }
                },
                webView.observe(\.hasOnlySecureContent, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self, weak view] in
                        guard let self, let view, self.boundWebView === view else { return }
                        self.scheduleSnapshot(from: view)
                    }
                },
            ]

            scheduleSnapshot(from: webView)
        }

        public func unbind() {
            pendingSnapshotTask?.cancel()
            pendingSnapshotTask = nil
            for observation in observations {
                observation.invalidate()
            }
            observations.removeAll()
            lastEmittedSnapshot = nil
            lastEmittedMinimized = nil
            lastProgressEmitUptime = 0
            if boundWebView?.scrollView.delegate === self {
                boundWebView?.scrollView.delegate = nil
            }
            boundWebView = nil
        }

        private func scheduleSnapshot(from webView: WKWebView) {
            guard pendingSnapshotTask == nil else { return }
            pendingSnapshotTask = Task { @MainActor [weak self, weak webView] in
                guard let self else { return }
                self.pendingSnapshotTask = nil
                guard !Task.isCancelled, let webView, self.boundWebView === webView else { return }
                self.emitSnapshot(from: webView)
            }
        }

        private func emitSnapshot(from webView: WKWebView) {
            let next = WebViewObservableUpdate(
                title: webView.title ?? "",
                urlString: webView.url?.absoluteString ?? "",
                isLoading: webView.isLoading,
                estimatedProgress: webView.estimatedProgress,
                canGoBack: webView.canGoBack,
                canGoForward: webView.canGoForward,
                hasOnlySecureContent: webView.hasOnlySecureContent
            )
            let now = ProcessInfo.processInfo.systemUptime
            if let prev = lastEmittedSnapshot {
                if prev == next {
                    return
                }
                let onlyProgressChanged = prev.title == next.title
                    && prev.urlString == next.urlString
                    && prev.isLoading == next.isLoading
                    && prev.canGoBack == next.canGoBack
                    && prev.canGoForward == next.canGoForward
                    && prev.hasOnlySecureContent == next.hasOnlySecureContent
                if onlyProgressChanged
                    && next.estimatedProgress < 0.99
                    && next.estimatedProgress > 0.01 {
                    let progressDelta = abs(next.estimatedProgress - prev.estimatedProgress)
                    let elapsed = now - lastProgressEmitUptime
                    if progressDelta < 0.08 || elapsed < 0.10 {
                        return
                    }
                }
            }
            lastEmittedSnapshot = next
            lastProgressEmitUptime = now
            onStateChanged(next)
        }

        private func emitScrollMinimized(_ minimized: Bool) {
            guard lastEmittedMinimized != minimized else { return }
            lastEmittedMinimized = minimized
            onScrollDirectionChanged(minimized)
        }

        public func scrollViewDidScroll(_ scrollView: UIScrollView) {
            let offsetY = scrollView.contentOffset.y
            let delta = offsetY - lastScrollOffsetY
            if offsetY <= 8 {
                emitScrollMinimized(false)
                lastScrollOffsetY = offsetY
                return
            }
            guard scrollView.isDragging || scrollView.isDecelerating else {
                lastScrollOffsetY = offsetY
                return
            }
            guard scrollView.contentSize.height > scrollView.bounds.height + 40 else {
                emitScrollMinimized(false)
                lastScrollOffsetY = offsetY
                return
            }
            if delta > 18 {
                emitScrollMinimized(true)
                lastScrollOffsetY = offsetY
            } else if delta < -14 {
                emitScrollMinimized(false)
                lastScrollOffsetY = offsetY
            }
        }
    }
}

public struct WebViewObservableUpdate: Sendable, Equatable {
    public let title: String
    public let urlString: String
    public let isLoading: Bool
    public let estimatedProgress: Double
    public let canGoBack: Bool
    public let canGoForward: Bool
    public let hasOnlySecureContent: Bool

    public init(
        title: String,
        urlString: String,
        isLoading: Bool,
        estimatedProgress: Double,
        canGoBack: Bool,
        canGoForward: Bool,
        hasOnlySecureContent: Bool
    ) {
        self.title = title
        self.urlString = urlString
        self.isLoading = isLoading
        self.estimatedProgress = estimatedProgress
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
        self.hasOnlySecureContent = hasOnlySecureContent
    }
}
