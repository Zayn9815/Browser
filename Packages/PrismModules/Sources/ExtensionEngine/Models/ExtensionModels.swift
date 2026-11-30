import Foundation

public enum ExtensionKind: String, Sendable, Codable, Equatable, CaseIterable {
    case webExtension
    case userScript
    case userStyle
}

public enum ExtensionRunAt: String, Sendable, Codable, Equatable, CaseIterable {
    case documentStart = "document_start"
    case documentEnd = "document_end"
    case documentIdle = "document_idle"

    public init(parsing raw: String?) {
        guard let normalized = raw?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
        else {
            self = .documentIdle
            return
        }
        switch normalized {
        case "document_start":
            self = .documentStart
        case "document_end":
            self = .documentEnd
        case "document_idle", "context_menu":
            self = .documentIdle
        default:
            self = .documentIdle
        }
    }
}

public enum ExtensionStorageArea: String, Sendable, Codable, Equatable, CaseIterable {
    case local
    case sync
    case session
}

public enum JSONValue: Sendable, Codable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let boolValue = try? container.decode(Bool.self) {
            self = .bool(boolValue)
        } else if let doubleValue = try? container.decode(Double.self) {
            self = .number(doubleValue)
        } else if let stringValue = try? container.decode(String.self) {
            self = .string(stringValue)
        } else if let arrayValue = try? container.decode([JSONValue].self) {
            self = .array(arrayValue)
        } else if let objectValue = try? container.decode([String: JSONValue].self) {
            self = .object(objectValue)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSONValue"
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let value):
            try container.encode(value)
        case .number(let value):
            try container.encode(value)
        case .string(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        }
    }

    public var foundationObject: Any {
        switch self {
        case .null:
            return NSNull()
        case .bool(let value):
            return value
        case .number(let value):
            return value
        case .string(let value):
            return value
        case .array(let value):
            return value.map(\.foundationObject)
        case .object(let value):
            return value.mapValues(\.foundationObject)
        }
    }

    public static func from(foundationObject value: Any) -> JSONValue? {
        switch value {
        case is NSNull:
            return .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            return .number(number.doubleValue)
        case let string as String:
            return .string(string)
        case let array as [Any]:
            return .array(array.compactMap { JSONValue.from(foundationObject: $0) })
        case let dict as [String: Any]:
            var result: [String: JSONValue] = [:]
            result.reserveCapacity(dict.count)
            for (k, v) in dict {
                if let converted = JSONValue.from(foundationObject: v) {
                    result[k] = converted
                }
            }
            return .object(result)
        default:
            return nil
        }
    }
}

public struct StorageChange: Sendable, Codable, Equatable {
    public let oldValue: JSONValue?
    public let newValue: JSONValue?

    public init(oldValue: JSONValue? = nil, newValue: JSONValue? = nil) {
        self.oldValue = oldValue
        self.newValue = newValue
    }
}

public struct InstalledExtension: Identifiable, Sendable, Codable, Equatable {
    public let id: String
    public let kind: ExtensionKind
    public var name: String
    public var version: String
    public var description: String
    public var isEnabled: Bool
    public let installedAt: Date
    public var updatedAt: Date
    public var rootDirectoryPath: String
    public var manifest: ExtensionManifest?
    public var userScript: UserScriptMetadata?
    public var userStyle: UserStyleMetadata?
    public var grantedPermissions: [String]
    public var dnrRuleCount: Int
    public var hasBackgroundPage: Bool
    public var popupPath: String?
    public var optionsPath: String?
    public var iconPath: String?
    public var author: String
    public var hostAccessMode: HostAccessMode
    public var allowInIncognito: Bool
    public var isUnpackedDev: Bool

    public var summary: String { description }

    public var popupURL: URL? {
        guard let popupPath, !popupPath.isEmpty else { return nil }
        let clean = popupPath.hasPrefix("/") ? String(popupPath.dropFirst()) : popupPath
        return URL(string: "prism-ext://\(id)/\(clean)")
    }

    public var hasPopup: Bool {
        popupURL != nil
    }

    public var matchPatterns: [String] {
        var patterns: [String] = []
        if let manifest {
            if let hostPermissions = manifest.hostPermissions {
                patterns.append(contentsOf: hostPermissions)
            }
            if let contentScripts = manifest.contentScripts {
                for cs in contentScripts {
                    patterns.append(contentsOf: cs.matches)
                }
            }
        }
        if let userScript {
            patterns.append(contentsOf: userScript.matches)
            patterns.append(contentsOf: userScript.includes)
        }
        if let userStyle {
            for section in userStyle.sections {
                if section.isGlobal {
                    patterns.append("<all_urls>")
                } else {
                    patterns.append(contentsOf: section.urls)
                    patterns.append(contentsOf: section.domains.map { "*://*." + $0 + "/*" })
                }
            }
        }
        var seen = Set<String>()
        return patterns.filter { seen.insert($0).inserted }
    }

    public var excludePatterns: [String] {
        var patterns: [String] = []
        if let contentScripts = manifest?.contentScripts {
            for cs in contentScripts {
                if let excludes = cs.excludeMatches {
                    patterns.append(contentsOf: excludes)
                }
            }
        }
        if let userScript {
            patterns.append(contentsOf: userScript.excludeMatches)
            patterns.append(contentsOf: userScript.excludes)
        }
        return patterns
    }

    public var grants: [String] {
        if let userScript, !userScript.grants.isEmpty {
            return userScript.grants
        }
        return grantedPermissions
    }

    public var connectDomains: [String] {
        userScript?.connects ?? []
    }

    public init(
        id: String,
        kind: ExtensionKind,
        name: String,
        version: String,
        description: String = "",
        isEnabled: Bool = true,
        installedAt: Date = Date(),
        updatedAt: Date = Date(),
        rootDirectoryPath: String,
        manifest: ExtensionManifest? = nil,
        userScript: UserScriptMetadata? = nil,
        userStyle: UserStyleMetadata? = nil,
        grantedPermissions: [String] = [],
        dnrRuleCount: Int = 0,
        hasBackgroundPage: Bool = false,
        popupPath: String? = nil,
        optionsPath: String? = nil,
        iconPath: String? = nil,
        author: String? = nil,
        hostAccessMode: HostAccessMode = .onSpecificSites,
        allowInIncognito: Bool = false,
        isUnpackedDev: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.version = version
        self.description = description
        self.isEnabled = isEnabled
        self.installedAt = installedAt
        self.updatedAt = updatedAt
        self.rootDirectoryPath = rootDirectoryPath
        self.manifest = manifest
        self.userScript = userScript
        self.userStyle = userStyle
        self.grantedPermissions = grantedPermissions
        self.dnrRuleCount = dnrRuleCount
        self.hasBackgroundPage = hasBackgroundPage
        self.popupPath = popupPath
        self.optionsPath = optionsPath
        self.iconPath = iconPath
        self.author = author ?? userScript?.author ?? userStyle?.author ?? ""
        self.hostAccessMode = hostAccessMode
        self.allowInIncognito = allowInIncognito
        self.isUnpackedDev = isUnpackedDev
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, name, version, description, isEnabled, installedAt, updatedAt
        case rootDirectoryPath, manifest, userScript, userStyle, grantedPermissions
        case dnrRuleCount, hasBackgroundPage, popupPath, optionsPath, iconPath
        case author, hostAccessMode, allowInIncognito, isUnpackedDev
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.kind = try c.decode(ExtensionKind.self, forKey: .kind)
        self.name = try c.decode(String.self, forKey: .name)
        self.version = try c.decode(String.self, forKey: .version)
        self.description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.installedAt = try c.decodeIfPresent(Date.self, forKey: .installedAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.rootDirectoryPath = try c.decode(String.self, forKey: .rootDirectoryPath)
        self.manifest = try c.decodeIfPresent(ExtensionManifest.self, forKey: .manifest)
        self.userScript = try c.decodeIfPresent(UserScriptMetadata.self, forKey: .userScript)
        self.userStyle = try c.decodeIfPresent(UserStyleMetadata.self, forKey: .userStyle)
        self.grantedPermissions = try c.decodeIfPresent([String].self, forKey: .grantedPermissions) ?? []
        self.dnrRuleCount = try c.decodeIfPresent(Int.self, forKey: .dnrRuleCount) ?? 0
        self.hasBackgroundPage = try c.decodeIfPresent(Bool.self, forKey: .hasBackgroundPage) ?? false
        self.popupPath = try c.decodeIfPresent(String.self, forKey: .popupPath)
        self.optionsPath = try c.decodeIfPresent(String.self, forKey: .optionsPath)
        self.iconPath = try c.decodeIfPresent(String.self, forKey: .iconPath)
        self.author = try c.decodeIfPresent(String.self, forKey: .author)
            ?? self.userScript?.author
            ?? self.userStyle?.author
            ?? ""
        self.hostAccessMode = try c.decodeIfPresent(HostAccessMode.self, forKey: .hostAccessMode) ?? .onSpecificSites
        self.allowInIncognito = try c.decodeIfPresent(Bool.self, forKey: .allowInIncognito) ?? false
        self.isUnpackedDev = try c.decodeIfPresent(Bool.self, forKey: .isUnpackedDev) ?? false
    }
}

public enum ExtensionEngineError: LocalizedError, Sendable, Equatable {
    case invalidCRXMagic
    case unsupportedCRXVersion(UInt32)
    case corruptCRXHeader(String)
    case missingZIPPayload
    case invalidArchive(String)
    case unsafeArchivePath(String)
    case symlinkNotAllowed(String)
    case archiveEntryLimitExceeded(Int)
    case archiveSizeLimitExceeded(UInt64)
    case missingManifest
    case invalidManifest(String)
    case invalidUserScript(String)
    case invalidUserStyle(String)
    case sriVerificationFailed(url: String)
    case unsupportedPackageFormat(String)
    case externalFetchFailed(url: String, detail: String)
    case extensionNotFound(String)
    case permissionDenied(String)
    case webAccessibleResourceDenied(String)
    case dnrCompilationFailed(String)
    case storageQuotaExceeded
    case invalidMessagePayload(String)

    public var errorDescription: String? {
        switch self {
        case .invalidCRXMagic:
            return "Invalid CRX file: missing 'Cr24' magic header."
        case .unsupportedCRXVersion(let version):
            return "Unsupported CRX format version: \(version)."
        case .corruptCRXHeader(let detail):
            return "Corrupt CRX header: \(detail)"
        case .missingZIPPayload:
            return "CRX payload does not contain a valid ZIP archive ('PK\\x03\\x04')."
        case .invalidArchive(let detail):
            return "Invalid extension archive: \(detail)"
        case .unsafeArchivePath(let path):
            return "Blocked unsafe archive path: \(path)"
        case .symlinkNotAllowed(let path):
            return "Symbolic links are not permitted in extension packages: \(path)"
        case .archiveEntryLimitExceeded(let limit):
            return "Extension package exceeds the maximum entry count of \(limit)."
        case .archiveSizeLimitExceeded(let limitBytes):
            return "Extension package exceeds the maximum uncompressed size of \(limitBytes) bytes."
        case .missingManifest:
            return "Extension package is missing manifest.json."
        case .invalidManifest(let detail):
            return "Invalid manifest.json: \(detail)"
        case .invalidUserScript(let detail):
            return "Invalid UserScript: \(detail)"
        case .invalidUserStyle(let detail):
            return "Invalid UserStyle: \(detail)"
        case .sriVerificationFailed(let url):
            return "Subresource integrity (SHA-256) verification failed for: \(url)"
        case .unsupportedPackageFormat(let ext):
            return "Unsupported extension package format: \(ext)"
        case .externalFetchFailed(let url, let detail):
            return "Failed to fetch external resource \(url): \(detail)"
        case .extensionNotFound(let id):
            return "Extension not found: \(id)"
        case .permissionDenied(let permission):
            return "Permission denied for extension action: \(permission)"
        case .webAccessibleResourceDenied(let path):
            return "Resource is not declared in web_accessible_resources: \(path)"
        case .dnrCompilationFailed(let detail):
            return "DeclarativeNetRequest rule compilation failed: \(detail)"
        case .storageQuotaExceeded:
            return "Extension storage quota exceeded."
        case .invalidMessagePayload(let detail):
            return "Invalid extension bridge message payload: \(detail)"
        }
    }
}
