import Foundation
import Observation
import WebKit

@Observable
@MainActor
public final class FindInPageService {
    public var isPresented = false

    public init() {}

    public func presentNativeFindNavigator(in webView: WKWebView?) {
        guard let webView else { return }
        webView.isFindInteractionEnabled = true
        webView.findInteraction?.presentFindNavigator(showingReplace: false)
        isPresented = true
    }

    public func dismissNativeFindNavigator(in webView: WKWebView?) {
        webView?.findInteraction?.dismissFindNavigator()
        isPresented = false
    }

    public func dismiss() {
        isPresented = false
    }
}
