import Foundation
import SwiftData

@Model
public final class ExtensionRecord {
    @Attribute(.unique) public var extensionID: String = ""
    public var name: String = ""
    public var version: String = "1.0.0"
    public var summary: String = ""
    public var author: String = ""
    public var kindRaw: String = "userscript"
    public var isEnabled: Bool = true
    public var allowInIncognito: Bool = false
    public var hostAccessModeRaw: String = "onSpecificSites"
    public var packageRelativePath: String = ""
    public var sourceURLString: String? = nil
    public var homepageURLString: String? = nil
    public var matchPatternsJSON: String = "[]"
    public var excludePatternsJSON: String = "[]"
    public var connectDomainsJSON: String = "[]"
    public var grantsJSON: String = "[]"
    public var hasPopup: Bool = false
    public var popupRelativePath: String? = nil
    public var iconRelativePath: String? = nil
    public var isUnpackedDev: Bool = false
    public var lastSyncedAt: Date? = nil
    public var installedAt: Date = Date.now
    public var updatedAt: Date = Date.now

    public init(
        extensionID: String = "",
        name: String = "",
        version: String = "1.0.0",
        summary: String = "",
        author: String = "",
        kindRaw: String = "userscript",
        isEnabled: Bool = true,
        allowInIncognito: Bool = false,
        hostAccessModeRaw: String = "onSpecificSites",
        packageRelativePath: String = "",
        sourceURLString: String? = nil,
        homepageURLString: String? = nil,
        matchPatternsJSON: String = "[]",
        excludePatternsJSON: String = "[]",
        connectDomainsJSON: String = "[]",
        grantsJSON: String = "[]",
        hasPopup: Bool = false,
        popupRelativePath: String? = nil,
        iconRelativePath: String? = nil,
        isUnpackedDev: Bool = false,
        lastSyncedAt: Date? = nil,
        installedAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.extensionID = extensionID
        self.name = name
        self.version = version
        self.summary = summary
        self.author = author
        self.kindRaw = kindRaw
        self.isEnabled = isEnabled
        self.allowInIncognito = allowInIncognito
        self.hostAccessModeRaw = hostAccessModeRaw
        self.packageRelativePath = packageRelativePath
        self.sourceURLString = sourceURLString
        self.homepageURLString = homepageURLString
        self.matchPatternsJSON = matchPatternsJSON
        self.excludePatternsJSON = excludePatternsJSON
        self.connectDomainsJSON = connectDomainsJSON
        self.grantsJSON = grantsJSON
        self.hasPopup = hasPopup
        self.popupRelativePath = popupRelativePath
        self.iconRelativePath = iconRelativePath
        self.isUnpackedDev = isUnpackedDev
        self.lastSyncedAt = lastSyncedAt
        self.installedAt = installedAt
        self.updatedAt = updatedAt
    }
}
