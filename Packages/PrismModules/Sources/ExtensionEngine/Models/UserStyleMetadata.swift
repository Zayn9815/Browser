import Foundation

public struct UserStyleSection: Sendable, Codable, Equatable {
    public var urls: [String]
    public var urlPrefixes: [String]
    public var domains: [String]
    public var regexps: [String]
    public var css: String

    public init(
        urls: [String] = [],
        urlPrefixes: [String] = [],
        domains: [String] = [],
        regexps: [String] = [],
        css: String
    ) {
        self.urls = urls
        self.urlPrefixes = urlPrefixes
        self.domains = domains
        self.regexps = regexps
        self.css = css
    }

    public var isGlobal: Bool {
        urls.isEmpty && urlPrefixes.isEmpty && domains.isEmpty && regexps.isEmpty
    }
}

public struct UserStyleMetadata: Sendable, Codable, Equatable {
    public var name: String
    public var namespace: String?
    public var version: String
    public var description: String?
    public var author: String?
    public var homepageURL: String?
    public var preprocessor: String?
    public var sections: [UserStyleSection]
    public var styleFileName: String

    public init(
        name: String,
        namespace: String? = nil,
        version: String = "1.0.0",
        description: String? = nil,
        author: String? = nil,
        homepageURL: String? = nil,
        preprocessor: String? = nil,
        sections: [UserStyleSection] = [],
        styleFileName: String = "style.user.css"
    ) {
        self.name = name
        self.namespace = namespace
        self.version = version
        self.description = description
        self.author = author
        self.homepageURL = homepageURL
        self.preprocessor = preprocessor
        self.sections = sections
        self.styleFileName = styleFileName
    }
}
