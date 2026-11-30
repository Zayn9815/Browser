import Foundation
import SwiftData

@Model
public final class ExtensionPermissionRecord {
    @Attribute(.unique) public var compositeKey: String = ""
    public var extensionID: String = ""
    public var host: String = ""
    public var decisionRaw: String = "ask"
    public var grantedAt: Date = Date.now
    public var updatedAt: Date = Date.now

    public init(
        extensionID: String = "",
        host: String = "",
        decisionRaw: String = "ask",
        grantedAt: Date = .now,
        updatedAt: Date = .now
    ) {
        let normalizedHost = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.compositeKey = "\(extensionID)|\(normalizedHost)"
        self.extensionID = extensionID
        self.host = normalizedHost
        self.decisionRaw = decisionRaw
        self.grantedAt = grantedAt
        self.updatedAt = updatedAt
    }
}
