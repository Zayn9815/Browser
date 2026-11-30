import Foundation

public enum SearchBarPosition: String, Codable, Sendable, CaseIterable, Identifiable {
    case bottom
    case top

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bottom: return "Bottom"
        case .top: return "Top"
        }
    }
}

public struct BrowserSettingsSnapshot: Codable, Sendable, Equatable {
    // Shield & Protection
    public var blockAdsEasyList: Bool = true
    public var blockTrackersEasyPrivacy: Bool = true
    public var youTubeAdShieldEnabled: Bool = true
    public var blockPopups: Bool = true
    public var httpsOnlyEnabled: Bool = false
    public var stripTrackingParameters: Bool = true
    public var blockJavaScript: Bool = false

    // Appearance & Browsing
    public var searchBarPosition: SearchBarPosition = .bottom
    public var defaultPageZoom: Double = 1.0
    public var defaultRequestDesktopSite: Bool = false
    public var autoHideToolbarOnScroll: Bool = true
    public var openExternalAppLinks: Bool = true
    public var homepageURLString: String = ""

    // Media & Player
    public var mediaInterceptionEnabled: Bool = true
    public var autoPlayVideos: Bool = true
    public var autoLockLandscapeInPlayer: Bool = false

    // Tabs & Privacy
    public var maxLiveWebViews: Int = BrowserEngineDefaults.maxLiveWebViews
    public var restoreTabsOnStartup: Bool = true
    public var autoCloseIncognitoOnBackground: Bool = false
    public var privacyCurtainEnabled: Bool = true

    // Developer & Extensions
    public var developerModeEnabled: Bool = false
    public var webInspectorEnabled: Bool = false
    public var devToolsPreserveLogsOnNavigate: Bool = false
    public var autoWatchUnpackedExtensions: Bool = true

    public enum CodingKeys: String, CodingKey {
        case blockAdsEasyList
        case blockTrackersEasyPrivacy
        case youTubeAdShieldEnabled
        case blockPopups
        case httpsOnlyEnabled
        case stripTrackingParameters
        case blockJavaScript
        case searchBarPosition
        case defaultPageZoom
        case defaultRequestDesktopSite
        case autoHideToolbarOnScroll
        case openExternalAppLinks
        case homepageURLString
        case mediaInterceptionEnabled
        case autoPlayVideos
        case autoLockLandscapeInPlayer
        case maxLiveWebViews
        case restoreTabsOnStartup
        case autoCloseIncognitoOnBackground
        case privacyCurtainEnabled
        case developerModeEnabled
        case webInspectorEnabled
        case devToolsPreserveLogsOnNavigate
        case autoWatchUnpackedExtensions
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let defaults = BrowserSettingsSnapshot()
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.blockAdsEasyList = try container.decodeIfPresent(Bool.self, forKey: .blockAdsEasyList) ?? defaults.blockAdsEasyList
        self.blockTrackersEasyPrivacy = try container.decodeIfPresent(Bool.self, forKey: .blockTrackersEasyPrivacy) ?? defaults.blockTrackersEasyPrivacy
        self.youTubeAdShieldEnabled = try container.decodeIfPresent(Bool.self, forKey: .youTubeAdShieldEnabled) ?? defaults.youTubeAdShieldEnabled
        self.blockPopups = try container.decodeIfPresent(Bool.self, forKey: .blockPopups) ?? defaults.blockPopups
        self.httpsOnlyEnabled = try container.decodeIfPresent(Bool.self, forKey: .httpsOnlyEnabled) ?? defaults.httpsOnlyEnabled
        self.stripTrackingParameters = try container.decodeIfPresent(Bool.self, forKey: .stripTrackingParameters) ?? defaults.stripTrackingParameters
        self.blockJavaScript = try container.decodeIfPresent(Bool.self, forKey: .blockJavaScript) ?? defaults.blockJavaScript

        self.searchBarPosition = (try? container.decodeIfPresent(SearchBarPosition.self, forKey: .searchBarPosition)) ?? defaults.searchBarPosition
        let rawZoom = try container.decodeIfPresent(Double.self, forKey: .defaultPageZoom) ?? defaults.defaultPageZoom
        self.defaultPageZoom = rawZoom.isFinite ? min(1.50, max(0.75, rawZoom)) : defaults.defaultPageZoom
        self.defaultRequestDesktopSite = try container.decodeIfPresent(Bool.self, forKey: .defaultRequestDesktopSite) ?? defaults.defaultRequestDesktopSite
        self.autoHideToolbarOnScroll = try container.decodeIfPresent(Bool.self, forKey: .autoHideToolbarOnScroll) ?? defaults.autoHideToolbarOnScroll
        self.openExternalAppLinks = try container.decodeIfPresent(Bool.self, forKey: .openExternalAppLinks) ?? defaults.openExternalAppLinks
        self.homepageURLString = try container.decodeIfPresent(String.self, forKey: .homepageURLString) ?? defaults.homepageURLString

        self.mediaInterceptionEnabled = try container.decodeIfPresent(Bool.self, forKey: .mediaInterceptionEnabled) ?? defaults.mediaInterceptionEnabled
        self.autoPlayVideos = try container.decodeIfPresent(Bool.self, forKey: .autoPlayVideos) ?? defaults.autoPlayVideos
        self.autoLockLandscapeInPlayer = try container.decodeIfPresent(Bool.self, forKey: .autoLockLandscapeInPlayer) ?? defaults.autoLockLandscapeInPlayer

        let rawMaxLive = try container.decodeIfPresent(Int.self, forKey: .maxLiveWebViews) ?? defaults.maxLiveWebViews
        self.maxLiveWebViews = min(8, max(2, rawMaxLive))
        self.restoreTabsOnStartup = try container.decodeIfPresent(Bool.self, forKey: .restoreTabsOnStartup) ?? defaults.restoreTabsOnStartup
        self.autoCloseIncognitoOnBackground = try container.decodeIfPresent(Bool.self, forKey: .autoCloseIncognitoOnBackground) ?? defaults.autoCloseIncognitoOnBackground
        self.privacyCurtainEnabled = try container.decodeIfPresent(Bool.self, forKey: .privacyCurtainEnabled) ?? defaults.privacyCurtainEnabled

        self.developerModeEnabled = try container.decodeIfPresent(Bool.self, forKey: .developerModeEnabled) ?? defaults.developerModeEnabled
        self.webInspectorEnabled = try container.decodeIfPresent(Bool.self, forKey: .webInspectorEnabled) ?? defaults.webInspectorEnabled
        self.devToolsPreserveLogsOnNavigate = try container.decodeIfPresent(Bool.self, forKey: .devToolsPreserveLogsOnNavigate) ?? defaults.devToolsPreserveLogsOnNavigate
        self.autoWatchUnpackedExtensions = try container.decodeIfPresent(Bool.self, forKey: .autoWatchUnpackedExtensions) ?? defaults.autoWatchUnpackedExtensions
    }

    public var enabledAdBlockSourceLists: Set<String> {
        var lists: Set<String> = []
        if blockAdsEasyList { lists.insert("easylist") }
        if blockTrackersEasyPrivacy { lists.insert("easyprivacy") }
        return lists
    }

    public static func load(from defaults: UserDefaults = .standard) -> BrowserSettingsSnapshot {
        guard let data = defaults.data(forKey: "prismdm.v2.browserSettings"),
              var decoded = try? JSONDecoder().decode(BrowserSettingsSnapshot.self, from: data) else {
            defaults.set(true, forKey: "prismdm.v2.migratedAutoLockLandscapeDefaultOff")
            return BrowserSettingsSnapshot()
        }
        if !defaults.bool(forKey: "prismdm.v2.migratedAutoLockLandscapeDefaultOff") {
            decoded.autoLockLandscapeInPlayer = false
            decoded.save(to: defaults)
            defaults.set(true, forKey: "prismdm.v2.migratedAutoLockLandscapeDefaultOff")
        }
        return decoded
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: "prismdm.v2.browserSettings")
        }
    }
}

public enum URLTrackingSanitizer: Sendable {
    private static let trackingParamNames: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content",
        "utm_id", "utm_source_platform", "utm_creative_format", "utm_marketing_tactic",
        "fbclid", "gclid", "gbraid", "wbraid", "dclid", "msclkid", "yclid",
        "mc_cid", "mc_eid", "igshid", "mkt_tok", "_hsenc", "_hsmi",
        "oly_anon_id", "oly_enc_id", "vero_id", "ref_src", "ref_url"
    ]

    public static func sanitize(_ url: URL) -> URL {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems,
              !items.isEmpty else {
            return url
        }

        // Never strip query parameters on OAuth / authentication endpoints
        let host = (url.host ?? "").lowercased()
        if host.contains("accounts.google.") || host.contains("login.") || host.contains("oauth") {
            return url
        }

        let filtered = items.filter { !trackingParamNames.contains($0.name.lowercased()) }
        guard filtered.count != items.count else {
            return url
        }

        components.queryItems = filtered.isEmpty ? nil : filtered
        return components.url ?? url
    }

    public static func upgradeToHTTPSIfNeeded(_ url: URL, enabled: Bool) -> URL {
        guard enabled,
              url.scheme?.lowercased() == "http",
              let host = url.host?.lowercased(),
              host != "localhost",
              !host.hasPrefix("127."),
              !host.hasPrefix("192.168."),
              !host.hasPrefix("10.") else {
            return url
        }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.scheme = "https"
        return components?.url ?? url
    }
}
