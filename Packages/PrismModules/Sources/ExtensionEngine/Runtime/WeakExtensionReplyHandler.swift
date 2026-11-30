import Foundation
import WebKit

@MainActor
public protocol ExtensionReplyHandling: AnyObject {
    func handleBridgeMessage(_ message: WKScriptMessage) async -> (Any?, String?)
}

@MainActor
public final class WeakExtensionReplyHandler: NSObject, WKScriptMessageHandlerWithReply {
    public weak var delegate: (any ExtensionReplyHandling)?

    public init(delegate: (any ExtensionReplyHandling)? = nil) {
        self.delegate = delegate
        super.init()
    }

    public func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        guard let delegate else {
            return (nil, "Extension bridge handler is no longer active.")
        }
        return await delegate.handleBridgeMessage(message)
    }
}
