import Foundation

public struct ExtensionTabInfo: Sendable, Codable, Equatable {
    public let id: Int
    public let windowId: Int
    public let index: Int
    public let url: String?
    public let title: String?
    public let active: Bool
    public let incognito: Bool

    public init(
        id: Int,
        windowId: Int = 1,
        index: Int = 0,
        url: String? = nil,
        title: String? = nil,
        active: Bool = false,
        incognito: Bool = false
    ) {
        self.id = id
        self.windowId = windowId
        self.index = index
        self.url = url
        self.title = title
        self.active = active
        self.incognito = incognito
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "id": id,
            "windowId": windowId,
            "index": index,
            "active": active,
            "incognito": incognito,
        ]
        if let url { dict["url"] = url }
        if let title { dict["title"] = title }
        return dict
    }
}

@MainActor
public protocol ExtensionTabHost: AnyObject {
    func extensionQueryTabs(activeOnly: Bool?, urlPattern: String?) -> [ExtensionTabInfo]
    func extensionActiveTab() -> ExtensionTabInfo?
    func extensionCreateTab(url: URL, active: Bool) -> ExtensionTabInfo?
    func extensionUpdateTab(tabID: Int?, url: URL?, active: Bool?) -> ExtensionTabInfo?
    func extensionCloseTab(tabID: Int) -> Bool
    func extensionReloadTab(tabID: Int?) -> Bool
    func extensionExecuteScript(tabID: Int?, worldName: String, code: String) async throws -> Any?
    func extensionInsertCSS(tabID: Int?, css: String) async throws
    func extensionRemoveCSS(tabID: Int?, css: String) async throws
    func extensionSendMessageToTab(tabID: Int?, extensionID: String, payloadJSON: String) async throws -> Any?
}
