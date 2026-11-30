import Foundation

public struct UserScriptRequire: Sendable, Codable, Equatable {
    public var url: String
    public var sha256Hex: String?
    public var localFileName: String?

    public init(url: String, sha256Hex: String? = nil, localFileName: String? = nil) {
        self.url = url
        self.sha256Hex = sha256Hex
        self.localFileName = localFileName
    }
}

public struct UserScriptResource: Sendable, Codable, Equatable {
    public var name: String
    public var url: String
    public var sha256Hex: String?
    public var localFileName: String?

    public init(name: String, url: String, sha256Hex: String? = nil, localFileName: String? = nil) {
        self.name = name
        self.url = url
        self.sha256Hex = sha256Hex
        self.localFileName = localFileName
    }
}

public struct UserScriptMetadata: Sendable, Codable, Equatable {
    public var name: String
    public var namespace: String?
    public var version: String
    public var description: String?
    public var author: String?
    public var matches: [String]
    public var includes: [String]
    public var excludes: [String]
    public var excludeMatches: [String]
    public var runAt: ExtensionRunAt
    public var grants: [String]
    public var connects: [String]
    public var requires: [UserScriptRequire]
    public var resources: [UserScriptResource]
    public var noFrames: Bool
    public var homepageURL: String?
    public var downloadURL: String?
    public var updateURL: String?
    public var iconURL: String?
    public var scriptFileName: String

    public init(
        name: String,
        namespace: String? = nil,
        version: String = "1.0.0",
        description: String? = nil,
        author: String? = nil,
        matches: [String] = [],
        includes: [String] = [],
        excludes: [String] = [],
        excludeMatches: [String] = [],
        runAt: ExtensionRunAt = .documentEnd,
        grants: [String] = [],
        connects: [String] = [],
        requires: [UserScriptRequire] = [],
        resources: [UserScriptResource] = [],
        noFrames: Bool = false,
        homepageURL: String? = nil,
        downloadURL: String? = nil,
        updateURL: String? = nil,
        iconURL: String? = nil,
        scriptFileName: String = "script.user.js"
    ) {
        self.name = name
        self.namespace = namespace
        self.version = version
        self.description = description
        self.author = author
        self.matches = matches
        self.includes = includes
        self.excludes = excludes
        self.excludeMatches = excludeMatches
        self.runAt = runAt
        self.grants = grants
        self.connects = connects
        self.requires = requires
        self.resources = resources
        self.noFrames = noFrames
        self.homepageURL = homepageURL
        self.downloadURL = downloadURL
        self.updateURL = updateURL
        self.iconURL = iconURL
        self.scriptFileName = scriptFileName
    }
}
