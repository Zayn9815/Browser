import AdBlockEngine
import ExtensionEngine
import Foundation
import MediaInterceptor
import Observation
import ParallelDownloader
import PrismCore
import SwiftData
import UIKit
import VaultManager
import WebKit

public struct ExtractedReaderArticle: Identifiable, Sendable, Equatable, Codable {
    public let id: UUID
    public let title: String
    public let byline: String
    public let siteName: String
    public let excerpt: String
    public let contentHTML: String
    public let textLength: Int
    public let sourceURL: URL?

    public init(
        id: UUID = UUID(),
        title: String,
        byline: String,
        siteName: String,
        excerpt: String,
        contentHTML: String,
        textLength: Int,
        sourceURL: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.byline = byline
        self.siteName = siteName
        self.excerpt = excerpt
        self.contentHTML = contentHTML
        self.textLength = textLength
        self.sourceURL = sourceURL
    }
}

@MainActor
public enum PrismActiveSheet: Identifiable {
    case downloads
    case vault
    case settings
    case browserMenu
    case tabHistory
    case qrScanner
    case siteMenu
    case bookmarksHistory
    case googleSignIn
    case popup(BrowserPopupSession)
    case reader(ExtractedReaderArticle)
    case extensionsManager
    case extensionDetail(String)
    case extensionInstallReview(URL)
    case extensionPopup(String)
    case devToolsDrawer
    case extensionCodeEditor(String)

    nonisolated public var id: String {
        switch self {
        case .downloads: return "downloads"
        case .vault: return "vault"
        case .settings: return "settings"
        case .browserMenu: return "browserMenu"
        case .tabHistory: return "tabHistory"
        case .qrScanner: return "qrScanner"
        case .siteMenu: return "siteMenu"
        case .bookmarksHistory: return "bookmarksHistory"
        case .googleSignIn: return "googleSignIn"
        case .popup(let session): return "popup-\(session.id.uuidString)"
        case .reader(let article): return "reader-\(article.id.uuidString)"
        case .extensionsManager: return "extensionsManager"
        case .extensionDetail(let extID): return "extensionDetail-\(extID)"
        case .extensionInstallReview(let url): return "extensionInstallReview-\(url.absoluteString)"
        case .extensionPopup(let extID): return "extensionPopup-\(extID)"
        case .devToolsDrawer: return "devToolsDrawer"
        case .extensionCodeEditor(let extID): return "extensionCodeEditor-\(extID)"
        }
    }

    public var isPopup: Bool {
        if case .popup = self { return true }
        return false
    }
}

public struct BrowsingDataClearOptions: Sendable, Equatable {
    public var clearHistory: Bool
    public var clearCookies: Bool
    public var clearCaches: Bool
    public var clearTabSnapshots: Bool
    public var clearSitePreferences: Bool

    public init(
        clearHistory: Bool = true,
        clearCookies: Bool = true,
        clearCaches: Bool = true,
        clearTabSnapshots: Bool = true,
        clearSitePreferences: Bool = false
    ) {
        self.clearHistory = clearHistory
        self.clearCookies = clearCookies
        self.clearCaches = clearCaches
        self.clearTabSnapshots = clearTabSnapshots
        self.clearSitePreferences = clearSitePreferences
    }
}

@Observable
@MainActor
public final class BrowserStore: WebViewNavigationEventDelegate, ExtensionTabHost {
    public var tabs: [BrowserTabState] = []
    public var activeTabID: UUID
    public var selectedSearchEngine: SearchEngineOption = BrowserEngineDefaults.defaultSearchEngine
    public var globalDarkModeEnabled: Bool = false
    public var globalAdBlockEnabled: Bool = true
    public var allowlistedHosts: Set<String> = []
    public var settings: BrowserSettingsSnapshot

    public var isOmniboxExpanded: Bool = false
    public var omniboxText: String = ""
    @ObservationIgnored private var _isChromeMinimized: Bool = false
    public var isChromeMinimized: Bool {
        get {
            access(keyPath: \.isChromeMinimized)
            return _isChromeMinimized
        }
        set {
            guard _isChromeMinimized != newValue else { return }
            withMutation(keyPath: \.isChromeMinimized) {
                _isChromeMinimized = newValue
            }
        }
    }

    public func setChromeMinimized(_ minimized: Bool) {
        let effective = (settings.autoHideToolbarOnScroll && !activeTab.isStartPage) ? minimized : false
        guard _isChromeMinimized != effective else { return }
        isChromeMinimized = effective
    }
    public var isTabGridPresented: Bool = false
    public var openGoogleAccountManagement: Bool = false

    // Unified single-sheet coordinator with pending queue
    public var activeSheet: PrismActiveSheet?
    public var pendingSheet: PrismActiveSheet?

    // Legacy sheet flags bridged cleanly to activeSheet for full compatibility
    public var isTabHistoryPresented: Bool {
        get { if case .tabHistory = activeSheet { return true }; return false }
        set {
            if newValue {
                presentSheet(.tabHistory)
            } else if case .tabHistory = activeSheet {
                activeSheet = nil
            }
        }
    }

    public var isQRScannerPresented: Bool {
        get { if case .qrScanner = activeSheet { return true }; return false }
        set {
            if newValue {
                presentSheet(.qrScanner)
            } else if case .qrScanner = activeSheet {
                activeSheet = nil
            }
        }
    }

    public var isSiteMenuPresented: Bool {
        get { if case .siteMenu = activeSheet { return true }; return false }
        set {
            if newValue {
                presentSheet(.siteMenu)
            } else if case .siteMenu = activeSheet {
                activeSheet = nil
            }
        }
    }

    public var isBrowserMenuPresented: Bool {
        get { if case .browserMenu = activeSheet { return true }; return false }
        set {
            if newValue {
                presentSheet(.browserMenu)
            } else if case .browserMenu = activeSheet {
                activeSheet = nil
            }
        }
    }

    public var isBookmarksHistoryPresented: Bool {
        get { if case .bookmarksHistory = activeSheet { return true }; return false }
        set {
            if newValue {
                presentSheet(.bookmarksHistory)
            } else if case .bookmarksHistory = activeSheet {
                activeSheet = nil
            }
        }
    }

    public var isGoogleSignInPresented: Bool {
        get { if case .googleSignIn = activeSheet { return true }; return false }
        set {
            if newValue {
                presentSheet(.googleSignIn)
            } else if case .googleSignIn = activeSheet {
                activeSheet = nil
            }
        }
    }

    public var activeReaderArticle: ExtractedReaderArticle? {
        get {
            if case .reader(let article) = activeSheet { return article }
            return nil
        }
        set {
            if let article = newValue {
                presentSheet(.reader(article))
            } else if case .reader = activeSheet {
                activeSheet = nil
            }
        }
    }

    public var activeDialog: BrowserDialogRequest?
    public var activePopupSession: BrowserPopupSession?
    public var statusToastMessage: String?
    public var blockedPopupsCount: Int = 0

    public let adBlockCompiler: AdBlockRuleCompiler
    public let trackerMonitor: TrackerShieldMonitor
    public let mediaInterceptor: MediaInterceptorCoordinator
    public let webViewPool: WebViewLRUPool
    public var findInPageService: FindInPageService
    public let authService: BiometricAuthService
    public let googleAccount: GoogleAccountManager
    public let shortcutStore: StartPageShortcutStore
    public let translationService: PageTranslationService
    public let activeTabGrants: ActiveTabGrantStore
    public let extensionCoordinator: ExtensionRuntimeCoordinator
    public let devToolsStore: DevToolsSessionStore

    public weak var downloadCoordinator: (any ParallelDownloadCoordinating)?
    public var onDownloadEnqueuedToast: (@MainActor (String) -> Void)?
    public var onOpenYTDLPPicker: (@MainActor (URL, BrowserSessionContext?) -> Void)?

    private var modelContext: ModelContext?
    private let archiveExporter: WebArchiveExporter
    private var toastClearTask: Task<Void, Never>?
    @ObservationIgnored private var persistTabsTask: Task<Void, Never>?
    @ObservationIgnored private var startPageTabIDs: Set<UUID> = []

    private let tabsPersistenceKey = "prismdm.v1.normalTabs"
    private let searchEngineKey = "prismdm.v1.searchEngine"
    private let globalDarkModeKey = "prismdm.v1.globalDarkMode"
    private let globalAdBlockKey = "prismdm.v1.globalAdBlock"

    public init(
        adBlockCompiler: AdBlockRuleCompiler = .shared,
        authService: BiometricAuthService = .shared,
        fileService: VaultFileService = .shared,
        googleAccount: GoogleAccountManager = .shared
    ) {
        let loadedSettings = BrowserSettingsSnapshot.load()
        self.settings = loadedSettings
        self.adBlockCompiler = adBlockCompiler
        self.googleAccount = googleAccount
        self.shortcutStore = StartPageShortcutStore()
        self.translationService = PageTranslationService()
        self.activeTabGrants = ActiveTabGrantStore()
        self.extensionCoordinator = ExtensionRuntimeCoordinator()
        self.devToolsStore = DevToolsSessionStore()
        let monitor = TrackerShieldMonitor()
        self.trackerMonitor = monitor
        let interceptor = MediaInterceptorCoordinator()
        interceptor.isEnabled = loadedSettings.mediaInterceptionEnabled
        self.mediaInterceptor = interceptor
        let pool = WebViewLRUPool(
            maxLiveWebViews: loadedSettings.maxLiveWebViews,
            adBlockCompiler: adBlockCompiler,
            trackerMonitor: monitor
        )
        pool.applyTopContentInset(loadedSettings.searchBarPosition == .top ? 64 : 0)
        pool.configureAdditionalScripts = { [weak interceptor] controller, tabID in
            interceptor?.attach(to: controller, tabID: tabID)
        }
        pool.extensionCoordinator = self.extensionCoordinator
        pool.activeTabGrants = self.activeTabGrants
        self.webViewPool = pool
        self.findInPageService = FindInPageService()
        self.authService = authService
        self.archiveExporter = WebArchiveExporter(fileService: fileService)

        if let savedEngineRaw = UserDefaults.standard.string(forKey: searchEngineKey),
           let engine = SearchEngineOption(rawValue: savedEngineRaw) {
            self.selectedSearchEngine = engine
        }
        self.globalDarkModeEnabled = UserDefaults.standard.bool(forKey: globalDarkModeKey)
        if UserDefaults.standard.object(forKey: globalAdBlockKey) != nil {
            self.globalAdBlockEnabled = UserDefaults.standard.bool(forKey: globalAdBlockKey)
        }

        let restored = loadedSettings.restoreTabsOnStartup ? Self.loadPersistedTabs(key: tabsPersistenceKey) : []
        if !restored.isEmpty {
            self.tabs = restored
            self.activeTabID = restored[0].id
        } else {
            let homeURL = loadedSettings.homepageURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            let initial = BrowserTabState(
                title: homeURL.isEmpty ? "Start Page" : (URL(string: homeURL)?.host ?? "Home"),
                urlString: homeURL,
                preferDesktopUserAgent: loadedSettings.defaultRequestDesktopSite
            )
            self.tabs = [initial]
            self.activeTabID = initial.id
        }
        self.extensionCoordinator.setTabHost(self)
        self.extensionCoordinator.onExtensionsDidChange = { [weak self] shouldReloadActiveTab in
            self?.rebuildExtensionsOnAllLiveTabs(reloadActive: shouldReloadActiveTab)
        }
        self.extensionCoordinator.onStorageChangedBroadcast = { [weak self] extensionID, area, changesJSON in
            self?.webViewPool.broadcastExtensionStorageChanged(
                extensionID: extensionID,
                area: area,
                changesJSON: changesJSON
            )
        }
        // Load installed extensions from disk immediately at startup so live tabs receive them right away
        Task { @MainActor [weak self] in
            await self?.extensionCoordinator.loadExtensions()
        }
    }

    public var currentSettingsSnapshot: BrowserSettingsSnapshot {
        settings
    }

    public func attachModelContext(_ context: ModelContext) {
        guard modelContext == nil else { return }
        self.modelContext = context
        loadSitePreferencesFromSwiftData()

        // Pre-warm offline AdBlock rule lists and refresh Google session asynchronously without blocking launch
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = try? await self.adBlockCompiler.prepareRuleLists(
                allowlistedHosts: self.allowlistedHosts,
                enabledSourceLists: self.settings.enabledAdBlockSourceLists
            )
            await self.googleAccount.refreshSessionStatus()
            await self.extensionCoordinator.loadExtensions()
        }
    }

    public var activeTab: BrowserTabState {
        tabs.first(where: { $0.id == activeTabID }) ?? tabs[0]
    }

    public var activeTabIndex: Int? {
        tabs.firstIndex(where: { $0.id == activeTabID })
    }

    public var normalTabs: [BrowserTabState] {
        tabs.filter { !$0.isIncognito }
    }

    public var incognitoTabs: [BrowserTabState] {
        tabs.filter(\.isIncognito)
    }

    public func activeWebView(autoLoadInitialURL: Bool = true) -> WKWebView {
        webViewPool.webView(
            for: activeTab,
            globalDarkMode: globalDarkModeEnabled,
            allowlistedHosts: effectiveAllowlistedHosts,
            settings: settings,
            delegate: self,
            autoLoadInitialURL: autoLoadInitialURL
        )
    }

    public var effectiveAllowlistedHosts: Set<String> {
        globalAdBlockEnabled ? allowlistedHosts : ["*"]
    }

    // MARK: - Unified Sheet Coordinator

    public func presentSheet(_ sheet: PrismActiveSheet) {
        if activeSheet == nil {
            activeSheet = sheet
        } else if activeSheet?.id != sheet.id {
            pendingSheet = sheet
            activeSheet = nil
        }
    }

    public func handleSheetDismissed(wasPopup: Bool = false) {
        if wasPopup {
            if let session = activePopupSession {
                session.teardown()
                activePopupSession = nil
            }
            Task { @MainActor [weak self] in
                await self?.googleAccount.refreshSessionStatus()
            }
        }
        if let next = pendingSheet {
            pendingSheet = nil
            activeSheet = next
        }
    }

    public func presentGoogleSignIn(manageAccount: Bool = false) {
        openGoogleAccountManagement = manageAccount
        presentSheet(.googleSignIn)
    }

    // MARK: - Navigation Actions

    public func navigate(toInput input: String) {
        guard let targetURL = selectedSearchEngine.resolveNavigationURL(from: input) else { return }
        navigate(to: targetURL)
    }

    public func navigateToHomepage() {
        let trimmed = settings.homepageURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, let url = selectedSearchEngine.resolveNavigationURL(from: trimmed) {
            navigate(to: url)
        } else if let idx = activeTabIndex {
            dismissKeyboardIfNeeded()
            if isOmniboxExpanded {
                isOmniboxExpanded = false
            }
            let currentTabID = activeTabID
            startPageTabIDs.insert(currentTabID)
            if let webView = webViewPool.existingWebView(for: currentTabID) {
                webView.stopLoading()
                Task { @MainActor in
                    await webView.pauseAllMediaPlayback()
                }
            }
            var tab = tabs[idx]
            tab.urlString = ""
            tab.title = tab.isIncognito ? "Private Tab" : "Start Page"
            tab.isLoading = false
            tab.estimatedProgress = 0
            tab.hasOnlySecureContent = true
            tab.canGoBack = false
            tabs[idx] = tab
            if !omniboxText.isEmpty {
                omniboxText = ""
            }
            isChromeMinimized = false
            persistNormalTabs()
        }
    }

    public func navigate(to url: URL) {
        startPageTabIDs.remove(activeTabID)
        if let idx = activeTabIndex {
            var tab = tabs[idx]
            tab.urlString = url.absoluteString
            tab.lastAccessedAt = .now
            if tab.title == "Start Page" || tab.title == "New Tab" {
                tab.title = url.host ?? url.absoluteString
            }
            tabs[idx] = tab
        }
        if omniboxText != url.absoluteString {
            omniboxText = url.absoluteString
        }
        if isOmniboxExpanded {
            isOmniboxExpanded = false
        }
        trackerMonitor.resetCount(for: activeTabID)

        let webView = activeWebView(autoLoadInitialURL: false)
        applySitePreferencesIfPresent(for: url.host?.lowercased(), to: activeTabID, webView: webView)
        webView.load(URLRequest(url: url))
        persistNormalTabs()
    }

    public struct TabBackForwardItem: Identifiable, Sendable {
        public let id: String
        public let title: String
        public let urlString: String
        public let isBack: Bool
        public let offset: Int
    }

    public func backForwardHistoryItems() -> (back: [TabBackForwardItem], forward: [TabBackForwardItem]) {
        guard let webView = webViewPool.existingWebView(for: activeTabID) else { return ([], []) }
        let backList = webView.backForwardList.backList.reversed().enumerated().map { idx, item in
            TabBackForwardItem(
                id: "back-\(idx)-\(item.url.absoluteString)",
                title: (item.title?.isEmpty == false ? item.title! : (item.url.host ?? item.url.absoluteString)),
                urlString: item.url.absoluteString,
                isBack: true,
                offset: idx
            )
        }
        let forwardList = webView.backForwardList.forwardList.enumerated().map { idx, item in
            TabBackForwardItem(
                id: "fwd-\(idx)-\(item.url.absoluteString)",
                title: (item.title?.isEmpty == false ? item.title! : (item.url.host ?? item.url.absoluteString)),
                urlString: item.url.absoluteString,
                isBack: false,
                offset: idx
            )
        }
        return (backList, forwardList)
    }

    public func goToHistoryItem(_ entry: TabBackForwardItem) {
        guard let webView = webViewPool.existingWebView(for: activeTabID) else { return }
        startPageTabIDs.remove(activeTabID)
        if entry.isBack {
            let reversedBack = Array(webView.backForwardList.backList.reversed())
            if reversedBack.indices.contains(entry.offset) {
                webView.go(to: reversedBack[entry.offset])
            }
        } else {
            let fwd = webView.backForwardList.forwardList
            if fwd.indices.contains(entry.offset) {
                webView.go(to: fwd[entry.offset])
            }
        }
    }

    public func goBack() {
        guard !activeTab.isStartPage else { return }
        dismissKeyboardIfNeeded()
        if isOmniboxExpanded {
            isOmniboxExpanded = false
        }
        guard let webView = webViewPool.existingWebView(for: activeTabID) else {
            navigateToHomepage()
            return
        }
        guard webView.canGoBack else {
            navigateToHomepage()
            return
        }
        if let backItem = webView.backForwardList.backItem,
           !Self.isBlankURLString(backItem.url.absoluteString) {
            webView.goBack()
        } else if let realBackItem = webView.backForwardList.backList.last(where: {
            !Self.isBlankURLString($0.url.absoluteString)
        }) {
            webView.go(to: realBackItem)
        } else {
            navigateToHomepage()
        }
    }

    public func goForward() {
        guard let webView = webViewPool.existingWebView(for: activeTabID), webView.canGoForward else { return }
        startPageTabIDs.remove(activeTabID)
        webView.goForward()
    }

    public func reloadOrStop() {
        guard let webView = webViewPool.existingWebView(for: activeTabID) else {
            if let idx = activeTabIndex {
                tabs[idx].isLoading = false
                tabs[idx].estimatedProgress = 0
            }
            return
        }
        if webView.isLoading || activeTab.isLoading {
            webView.stopLoading()
            if let idx = activeTabIndex {
                tabs[idx].isLoading = false
                tabs[idx].estimatedProgress = 0
            }
        } else {
            webView.reload()
        }
    }

    public func selectSearchEngine(_ engine: SearchEngineOption) {
        selectedSearchEngine = engine
        UserDefaults.standard.set(engine.rawValue, forKey: searchEngineKey)
    }

    // MARK: - Tab Management (Lazy Instantiation + LRU Pool)

    @discardableResult
    public func createTab(url: URL? = nil, isIncognito: Bool = false, activate: Bool = true) -> UUID {
        let outgoingID = activeTabID
        let outgoingIncognito = activeTab.isIncognito

        let newTab = BrowserTabState(
            title: url?.host ?? (isIncognito ? "Private Tab" : "Start Page"),
            urlString: url?.absoluteString ?? "",
            isIncognito: isIncognito,
            preferDesktopUserAgent: settings.defaultRequestDesktopSite
        )
        tabs.append(newTab)

        if activate {
            Task { @MainActor [weak self] in
                _ = await self?.webViewPool.captureSnapshotAndState(for: outgoingID, isIncognito: outgoingIncognito)
            }
            activeTabID = newTab.id
            webViewPool.suspendBackgroundMedia(except: newTab.id)
            omniboxText = url?.absoluteString ?? ""
            isChromeMinimized = false
            if let url {
                let webView = activeWebView(autoLoadInitialURL: false)
                webView.load(URLRequest(url: url))
            }
        }

        persistNormalTabs()
        return newTab.id
    }

    public func selectTab(_ tabID: UUID) {
        guard tabID != activeTabID, tabs.contains(where: { $0.id == tabID }) else {
            isTabGridPresented = false
            return
        }

        let outgoingID = activeTabID
        let outgoingIncognito = activeTab.isIncognito
        Task { @MainActor [weak self] in
            _ = await self?.webViewPool.captureSnapshotAndState(for: outgoingID, isIncognito: outgoingIncognito)
        }

        activeTabID = tabID
        if let idx = activeTabIndex {
            tabs[idx].lastAccessedAt = .now
            omniboxText = tabs[idx].urlString
        }
        webViewPool.suspendBackgroundMedia(except: tabID)
        translationService.dismissBanner()
        isChromeMinimized = false
        isTabGridPresented = false
        persistNormalTabs()
    }

    public func canSelectAdjacentTab(delta: Int) -> Bool {
        let sameModeTabs = tabs.filter { $0.isIncognito == activeTab.isIncognito }
        guard sameModeTabs.count > 1,
              let currentPos = sameModeTabs.firstIndex(where: { $0.id == activeTabID }) else {
            return false
        }
        return sameModeTabs.indices.contains(currentPos + delta)
    }

    @discardableResult
    public func selectAdjacentTab(delta: Int) -> Bool {
        let sameModeTabs = tabs.filter { $0.isIncognito == activeTab.isIncognito }
        guard sameModeTabs.count > 1,
              let currentPos = sameModeTabs.firstIndex(where: { $0.id == activeTabID }) else {
            return false
        }
        let targetPos = currentPos + delta
        guard sameModeTabs.indices.contains(targetPos) else {
            return false
        }
        selectTab(sameModeTabs[targetPos].id)
        return true
    }

    public func closeTab(_ tabID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let removed = tabs.remove(at: idx)
        startPageTabIDs.remove(removed.id)
        webViewPool.closeTab(tabID: removed.id, isIncognito: removed.isIncognito)
        mediaInterceptor.clearTab(removed.id)
        activeTabGrants.revokeAll(forTabID: removed.id)

        if tabs.isEmpty {
            let fresh = BrowserTabState(
                title: "Start Page",
                urlString: "",
                preferDesktopUserAgent: settings.defaultRequestDesktopSite
            )
            tabs = [fresh]
            activeTabID = fresh.id
            omniboxText = ""
        } else if activeTabID == tabID {
            let nextIndex = min(idx, tabs.count - 1)
            activeTabID = tabs[nextIndex].id
            omniboxText = tabs[nextIndex].urlString
        }
        persistNormalTabs()
    }

    public func closeAllNormalTabs() {
        let normalIDs = normalTabs.map(\.id)
        for id in normalIDs {
            startPageTabIDs.remove(id)
            webViewPool.closeTab(tabID: id, isIncognito: false)
            mediaInterceptor.clearTab(id)
        }
        tabs.removeAll { !$0.isIncognito }
        let fresh = BrowserTabState(
            title: "Start Page",
            urlString: "",
            preferDesktopUserAgent: settings.defaultRequestDesktopSite
        )
        tabs.insert(fresh, at: 0)
        if !tabs.contains(where: { $0.id == activeTabID }) {
            activeTabID = fresh.id
            omniboxText = ""
        }
        persistNormalTabs()
    }

    public func switchToNormalTab() {
        if let existingNormal = normalTabs.first {
            selectTab(existingNormal.id)
        } else {
            createTab(url: nil, isIncognito: false, activate: true)
        }
    }

    public func closeAllIncognitoTabs() {
        let privateIDs = incognitoTabs.map(\.id)
        webViewPool.purgeIncognitoCaches(incognitoTabIDs: privateIDs)
        for id in privateIDs {
            startPageTabIDs.remove(id)
            mediaInterceptor.clearTab(id)
        }
        activeTabGrants.revokeAll(forTabIDs: privateIDs)
        tabs.removeAll { $0.isIncognito }
        if tabs.isEmpty {
            let fresh = BrowserTabState(
                title: "Start Page",
                urlString: "",
                preferDesktopUserAgent: settings.defaultRequestDesktopSite
            )
            tabs = [fresh]
            activeTabID = fresh.id
        } else if !tabs.contains(where: { $0.id == activeTabID }) {
            activeTabID = tabs[0].id
        }
        omniboxText = activeTab.urlString
        persistNormalTabs()
    }

    public func handleSceneBackgrounded(isBackgroundAudioActive: Bool) {
        if !isBackgroundAudioActive {
            webViewPool.suspendAllMedia()
        }
        if settings.autoCloseIncognitoOnBackground && !incognitoTabs.isEmpty {
            closeAllIncognitoTabs()
        }
        let currentID = activeTabID
        let currentIncognito = activeTab.isIncognito
        Task { @MainActor [weak self] in
            _ = await self?.webViewPool.captureSnapshotAndState(for: currentID, isIncognito: currentIncognito)
        }
        persistNormalTabs(immediate: true)
    }

    // MARK: - Granular Browsing Data Clearing

    public func clearBrowsingData(_ options: BrowsingDataClearOptions, modelContext: ModelContext? = nil) async {
        let targetContext = modelContext ?? self.modelContext

        var webTypes: Set<String> = []
        if options.clearCookies {
            webTypes.insert(WKWebsiteDataTypeCookies)
            webTypes.insert(WKWebsiteDataTypeSessionStorage)
        }
        if options.clearCaches {
            webTypes.insert(WKWebsiteDataTypeDiskCache)
            webTypes.insert(WKWebsiteDataTypeMemoryCache)
            webTypes.insert(WKWebsiteDataTypeFetchCache)
            webTypes.insert(WKWebsiteDataTypeOfflineWebApplicationCache)
            webTypes.insert(WKWebsiteDataTypeLocalStorage)
            webTypes.insert(WKWebsiteDataTypeIndexedDBDatabases)
            webTypes.insert(WKWebsiteDataTypeServiceWorkerRegistrations)
        }
        if !webTypes.isEmpty {
            await WKWebsiteDataStore.default().removeData(ofTypes: webTypes, modifiedSince: .distantPast)
        }

        if options.clearCookies {
            await googleAccount.refreshSessionStatus()
        }

        if options.clearHistory,
           let targetContext,
           let entries = try? targetContext.fetch(FetchDescriptor<HistoryRecord>()) {
            for entry in entries {
                targetContext.delete(entry)
            }
            try? targetContext.save()
        }

        if options.clearTabSnapshots {
            webViewPool.clearDiskSnapshotsAndStates()
        }

        if options.clearSitePreferences {
            clearAllSitePreferences()
        }

        showToast("Selected browsing data cleared.")
    }

    // MARK: - Site Controls & Browser Settings Mutators

    public var isActiveTabDarkModeEnabled: Bool {
        activeTab.darkModeOverride ?? globalDarkModeEnabled
    }

    public var isActiveSiteAdBlockEnabled: Bool {
        guard globalAdBlockEnabled, !settings.enabledAdBlockSourceLists.isEmpty else { return false }
        guard let host = activeTab.currentURL?.host?.lowercased() else { return true }
        return !AdBlockRuleCompiler.isHostAllowlisted(host, in: allowlistedHosts)
    }

    public func toggleGlobalDarkMode() {
        globalDarkModeEnabled.toggle()
        UserDefaults.standard.set(globalDarkModeEnabled, forKey: globalDarkModeKey)
        for tab in tabs {
            let effective = tab.darkModeOverride ?? globalDarkModeEnabled
            webViewPool.applyDarkMode(effective, to: tab.id)
        }
    }

    public func toggleActiveSiteDarkMode() {
        guard let idx = activeTabIndex else { return }
        let next = !(tabs[idx].darkModeOverride ?? globalDarkModeEnabled)
        tabs[idx].darkModeOverride = next
        webViewPool.applyDarkMode(next, to: activeTabID)
        if let host = tabs[idx].currentURL?.host?.lowercased(), !tabs[idx].isIncognito {
            upsertSitePreference(host: host) { $0.darkModeEnabled = next }
        }
    }

    public func toggleActiveTabDesktopUserAgent() {
        guard let idx = activeTabIndex else { return }
        tabs[idx].preferDesktopUserAgent.toggle()
        let preferDesktop = tabs[idx].preferDesktopUserAgent
        if let webView = webViewPool.existingWebView(for: activeTabID) {
            webView.customUserAgent = preferDesktop
                ? BrowserEngineDefaults.desktopUserAgent
                : BrowserEngineDefaults.mobileUserAgent
            webView.reload()
        }
        if let host = tabs[idx].currentURL?.host?.lowercased(), !tabs[idx].isIncognito {
            upsertSitePreference(host: host) { $0.preferDesktopUserAgent = preferDesktop }
        }
        persistNormalTabs()
    }

    public func setGlobalAdBlockEnabled(_ enabled: Bool) {
        globalAdBlockEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: globalAdBlockKey)
        reapplyAdBlockToAllLiveTabs(reloadActive: true)
    }

    public func setEasyListEnabled(_ enabled: Bool) {
        settings.blockAdsEasyList = enabled
        settings.save()
        reapplyAdBlockToAllLiveTabs(reloadActive: true)
    }

    public func setEasyPrivacyEnabled(_ enabled: Bool) {
        settings.blockTrackersEasyPrivacy = enabled
        settings.save()
        reapplyAdBlockToAllLiveTabs(reloadActive: true)
    }

    public func setBlockPopups(_ enabled: Bool) {
        settings.blockPopups = enabled
        settings.save()
        webViewPool.applyPopupBlocking(enabled)
    }

    public func setHTTPSOnlyEnabled(_ enabled: Bool) {
        settings.httpsOnlyEnabled = enabled
        settings.save()
    }

    public func setStripTrackingParameters(_ enabled: Bool) {
        settings.stripTrackingParameters = enabled
        settings.save()
    }

    public func setBlockJavaScript(_ enabled: Bool) {
        settings.blockJavaScript = enabled
        settings.save()
        webViewPool.applyJavaScriptBlocking(enabled, reloadTabID: activeTabID)
    }

    public func setDefaultPageZoom(_ zoom: Double) {
        let clamped = (max(0.75, min(1.50, zoom)) * 20.0).rounded() / 20.0
        settings.defaultPageZoom = clamped
        settings.save()
        webViewPool.applyPageZoom(clamped)
    }

    public func setDefaultRequestDesktopSite(_ enabled: Bool) {
        settings.defaultRequestDesktopSite = enabled
        settings.save()
        if let idx = activeTabIndex {
            tabs[idx].preferDesktopUserAgent = enabled
            if let webView = webViewPool.existingWebView(for: activeTabID) {
                webView.customUserAgent = enabled
                    ? BrowserEngineDefaults.desktopUserAgent
                    : BrowserEngineDefaults.mobileUserAgent
                webView.reload()
            }
        }
        persistNormalTabs()
    }

    public func setAutoHideToolbarOnScroll(_ enabled: Bool) {
        settings.autoHideToolbarOnScroll = enabled
        settings.save()
        if !enabled {
            isChromeMinimized = false
        }
    }

    public func setOpenExternalAppLinks(_ enabled: Bool) {
        settings.openExternalAppLinks = enabled
        settings.save()
    }

    public func setHomepageURLString(_ value: String) {
        settings.homepageURLString = value.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.save()
    }

    public func setMediaInterceptionEnabled(_ enabled: Bool) {
        settings.mediaInterceptionEnabled = enabled
        settings.save()
        mediaInterceptor.isEnabled = enabled
        webViewPool.applyMediaInterceptionEnabled(enabled)
    }

    public func setAutoPlayVideos(_ enabled: Bool) {
        settings.autoPlayVideos = enabled
        settings.save()
    }

    public func setAutoLockLandscapeInPlayer(_ enabled: Bool) {
        settings.autoLockLandscapeInPlayer = enabled
        settings.save()
    }

    public func setMaxLiveWebViews(_ limit: Int) {
        let clamped = max(2, min(8, limit))
        settings.maxLiveWebViews = clamped
        settings.save()
        webViewPool.setMaxLiveWebViews(clamped, activeTabID: activeTabID)
    }

    public func setRestoreTabsOnStartup(_ enabled: Bool) {
        settings.restoreTabsOnStartup = enabled
        settings.save()
    }

    public func setAutoCloseIncognitoOnBackground(_ enabled: Bool) {
        settings.autoCloseIncognitoOnBackground = enabled
        settings.save()
    }

    public func setPrivacyCurtainEnabled(_ enabled: Bool) {
        settings.privacyCurtainEnabled = enabled
        settings.save()
    }

    public func setSearchBarPosition(_ position: SearchBarPosition) {
        settings.searchBarPosition = position
        settings.save()
        webViewPool.applyTopContentInset(position == .top ? 64 : 0)
        isChromeMinimized = false
    }

    public func setYouTubeAdShieldEnabled(_ enabled: Bool) {
        settings.youTubeAdShieldEnabled = enabled
        settings.save()
        webViewPool.applyYouTubeAdShieldEnabled(enabled)
        reapplyAdBlockToAllLiveTabs(reloadActive: true)
    }

    public func translateActivePage(target: TranslationTargetLanguage? = nil) {
        guard activeTab.currentURL != nil,
              let webView = webViewPool.existingWebView(for: activeTabID) else {
            showToast("Open a webpage first to translate.")
            return
        }
        translationService.beginTranslation(in: webView, target: target)
    }

    public func restoreOriginalActivePage() {
        translationService.restoreOriginal()
    }

    public func openGoogleTranslateFallback() {
        guard let url = activeTab.currentURL,
              let fallback = translationService.googleTranslateURL(for: url) else {
            showToast("No webpage available to translate.")
            return
        }
        translationService.dismissBanner()
        navigate(to: fallback)
    }

    public func addAllowlistedHost(_ rawHost: String) {
        let cleaned = rawHost
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .split(separator: "/").first
            .map(String.init) ?? ""
        guard !cleaned.isEmpty, cleaned.contains(".") else { return }
        allowlistedHosts.insert(cleaned)
        upsertSitePreference(host: cleaned) { $0.adBlockEnabled = false }
        let shouldReload = AdBlockRuleCompiler.isHostAllowlisted(activeTab.currentURL?.host, in: [cleaned])
        reapplyAdBlockToAllLiveTabs(reloadActive: shouldReload)
    }

    public func removeAllowlistedHost(_ host: String) {
        let normalized = host.lowercased()
        allowlistedHosts.remove(normalized)
        upsertSitePreference(host: normalized) { $0.adBlockEnabled = true }
        let shouldReload = AdBlockRuleCompiler.isHostAllowlisted(activeTab.currentURL?.host, in: [normalized])
        reapplyAdBlockToAllLiveTabs(reloadActive: shouldReload)
    }

    public func clearAllSitePreferences() {
        allowlistedHosts.removeAll()
        if let modelContext, let records = try? modelContext.fetch(FetchDescriptor<SitePreferenceRecord>()) {
            for record in records {
                modelContext.delete(record)
            }
            try? modelContext.save()
        }
        reapplyAdBlockToAllLiveTabs(reloadActive: false)
    }

    public func toggleActiveSiteAdBlock() {
        guard let host = activeTab.currentURL?.host?.lowercased(), !host.isEmpty else {
            setGlobalAdBlockEnabled(!globalAdBlockEnabled)
            return
        }
        if allowlistedHosts.contains(host) {
            allowlistedHosts.remove(host)
            upsertSitePreference(host: host) { $0.adBlockEnabled = true }
            showToast("AdBlock enabled for \(host)")
        } else {
            allowlistedHosts.insert(host)
            upsertSitePreference(host: host) { $0.adBlockEnabled = false }
            showToast("AdBlock paused on \(host)")
        }
        let targetTabID = activeTabID
        let effectiveAllowlist = effectiveAllowlistedHosts
        let enabledLists = settings.enabledAdBlockSourceLists
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.webViewPool.applyAdBlockRules(
                to: targetTabID,
                siteHost: host,
                allowlistedHosts: effectiveAllowlist,
                enabledSourceLists: enabledLists,
                reloadAfter: true
            )
        }
    }

    private func reapplyAdBlockToAllLiveTabs(reloadActive: Bool) {
        let lists = settings.enabledAdBlockSourceLists
        let effectiveAllowlist = effectiveAllowlistedHosts
        let tabSnapshots = tabs.map { (id: $0.id, host: $0.currentURL?.host?.lowercased()) }
        let currentActiveID = activeTabID
        Task { @MainActor [weak self] in
            guard let self else { return }
            for tab in tabSnapshots {
                let shouldReload = reloadActive && tab.id == currentActiveID
                await self.webViewPool.applyAdBlockRules(
                    to: tab.id,
                    siteHost: tab.host,
                    allowlistedHosts: effectiveAllowlist,
                    enabledSourceLists: lists,
                    reloadAfter: shouldReload
                )
            }
        }
    }

    public func extractReaderArticle() async {
        guard let webView = webViewPool.existingWebView(for: activeTabID) else {
            showToast("Open a webpage first to use Reader Mode.")
            return
        }
        do {
            let rawResult: Any? = try await webView.evaluateJavaScript(
                "typeof window.__prismExtractReaderArticle === 'function' ? window.__prismExtractReaderArticle() : JSON.stringify({ error: 'Reader script unavailable.' })",
                in: nil,
                contentWorld: .defaultClient
            )
            guard let jsonString = rawResult as? String,
                  let data = jsonString.data(using: .utf8),
                  let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                showToast("Unable to parse article content.")
                return
            }
            if let errorMsg = dict["error"] as? String {
                showToast(errorMsg)
                return
            }
            let article = ExtractedReaderArticle(
                title: (dict["title"] as? String) ?? activeTab.title,
                byline: (dict["byline"] as? String) ?? "",
                siteName: (dict["siteName"] as? String) ?? activeTab.displayHost,
                excerpt: (dict["excerpt"] as? String) ?? "",
                contentHTML: (dict["contentHTML"] as? String) ?? "",
                textLength: (dict["textLength"] as? Int) ?? 0,
                sourceURL: webView.url ?? activeTab.currentURL
            )
            presentSheet(.reader(article))
        } catch {
            showToast("Reader Mode failed: \(error.localizedDescription)")
        }
    }

    public func exportCurrentPageAsWebArchive() async {
        guard let webView = webViewPool.existingWebView(for: activeTabID), webView.url != nil else {
            showToast("No loaded page to save.")
            return
        }
        do {
            let saved = try await archiveExporter.exportCurrentPage(
                from: webView,
                pageTitle: activeTab.title,
                isPrivate: activeTab.isIncognito
            )
            if let modelContext {
                let record = VaultItemRecord(
                    id: saved.id,
                    relativePath: saved.relativePath,
                    displayName: saved.displayName,
                    fileExtension: saved.fileExtension,
                    mimeType: saved.mimeType,
                    byteSize: saved.byteSize,
                    kind: saved.kind,
                    sourceURLString: saved.sourceURLString,
                    isPrivateVault: saved.isPrivateVault,
                    createdAt: saved.createdAt
                )
                modelContext.insert(record)
                try? modelContext.save()
            }
            showToast("Saved \(saved.displayName) to \(saved.isPrivateVault ? "Private Vault" : "Vault")")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func bookmarkActivePage() {
        guard let url = activeTab.currentURL, let modelContext else {
            showToast("Nothing to bookmark yet.")
            return
        }
        let targetString = url.absoluteString
        let descriptor = FetchDescriptor<BookmarkRecord>(
            predicate: #Predicate { $0.urlString == targetString }
        )
        if let existing = try? modelContext.fetch(descriptor), !existing.isEmpty {
            showToast("Page is already bookmarked.")
            return
        }
        let bookmark = BookmarkRecord(
            title: activeTab.title.isEmpty ? activeTab.displayHost : activeTab.title,
            urlString: targetString
        )
        modelContext.insert(bookmark)
        try? modelContext.save()
        showToast("Bookmarked \(bookmark.title)")
    }

    public func handleWebViewUpdate(_ update: WebViewObservableUpdate, for tabID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }

        guard !startPageTabIDs.contains(tabID) else { return }
        let incomingIsBlank = Self.isBlankURLString(update.urlString)

        var tab = tabs[idx]
        var didChange = false

        if !update.title.isEmpty && !incomingIsBlank && tab.title != update.title {
            tab.title = update.title
            didChange = true
        }

        if !update.urlString.isEmpty && !incomingIsBlank {
            if tab.urlString != update.urlString {
                tab.urlString = update.urlString
                didChange = true
            }
            if tabID == activeTabID && !isOmniboxExpanded && omniboxText != update.urlString {
                omniboxText = update.urlString
            }
        }

        if tab.isLoading != update.isLoading {
            tab.isLoading = update.isLoading
            didChange = true
        }

        let progressDelta = abs(tab.estimatedProgress - update.estimatedProgress)
        let isBoundaryProgress = (update.estimatedProgress == 0 || update.estimatedProgress >= 1.0)
            && tab.estimatedProgress != update.estimatedProgress
        if isBoundaryProgress || progressDelta >= 0.01 {
            tab.estimatedProgress = update.estimatedProgress
            didChange = true
        }

        if tab.canGoBack != update.canGoBack {
            tab.canGoBack = update.canGoBack
            didChange = true
        }

        if tab.canGoForward != update.canGoForward {
            tab.canGoForward = update.canGoForward
            didChange = true
        }

        if !incomingIsBlank && tab.hasOnlySecureContent != update.hasOnlySecureContent {
            tab.hasOnlySecureContent = update.hasOnlySecureContent
            didChange = true
        }

        let trackerCount = trackerMonitor.count(for: tabID)
        if tab.blockedTrackerCount != trackerCount {
            tab.blockedTrackerCount = trackerCount
            didChange = true
        }

        if didChange {
            tabs[idx] = tab
        }
    }

    public func showToast(_ message: String) {
        statusToastMessage = message
        toastClearTask?.cancel()
        toastClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled else { return }
            self?.statusToastMessage = nil
        }
    }

    // MARK: - WebViewNavigationEventDelegate

    public func navigationDidStartLoad(tabID: UUID, url: URL?) {
        guard !startPageTabIDs.contains(tabID) else { return }
        if let url, Self.isBlankURLString(url.absoluteString) {
            return
        }
        trackerMonitor.resetCount(for: tabID)
        mediaInterceptor.clearTab(tabID)
        activeTabGrants.revokeAll(forTabID: tabID)
        let isIncognito = tabs.first(where: { $0.id == tabID })?.isIncognito ?? false
        webViewPool.rebuildUserScripts(
            for: tabID,
            url: url,
            isIncognito: isIncognito,
            activeTabGrants: activeTabGrants,
            isDeveloperMode: settings.developerModeEnabled
        )
        if let idx = tabs.firstIndex(where: { $0.id == tabID }) {
            var tab = tabs[idx]
            var didChange = false
            if !tab.isLoading {
                tab.isLoading = true
                didChange = true
            }
            if tab.blockedTrackerCount != 0 {
                tab.blockedTrackerCount = 0
                didChange = true
            }
            if didChange {
                tabs[idx] = tab
            }
        }
    }

    public func navigationDidCommit(tabID: UUID, url: URL?, title: String?) {
        guard !startPageTabIDs.contains(tabID) else { return }
        if let url, Self.isBlankURLString(url.absoluteString) {
            return
        }
        guard let host = url?.host?.lowercased() else { return }
        if let webView = webViewPool.existingWebView(for: tabID) {
            applySitePreferencesIfPresent(for: host, to: tabID, webView: webView)
        }
    }

    public func navigationDidFinish(tabID: UUID, url: URL?, title: String?) {
        guard !startPageTabIDs.contains(tabID) else { return }
        if let url, Self.isBlankURLString(url.absoluteString) {
            return
        }
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        var tab = tabs[idx]
        var didChange = false
        if tab.isLoading {
            tab.isLoading = false
            didChange = true
        }
        let trackerCount = trackerMonitor.count(for: tabID)
        if tab.blockedTrackerCount != trackerCount {
            tab.blockedTrackerCount = trackerCount
            didChange = true
        }
        if let url {
            let abs = url.absoluteString
            if tab.urlString != abs {
                tab.urlString = abs
                didChange = true
            }
            if let title, !title.isEmpty, tab.title != title {
                tab.title = title
                didChange = true
            }
            if didChange {
                tabs[idx] = tab
            }
            if !tab.isIncognito {
                recordHistoryVisit(url: url, title: tab.title)
                persistNormalTabs()
                if let host = url.host?.lowercased(), host.hasSuffix("google.com") || host.hasSuffix("youtube.com") {
                    Task { @MainActor [weak self] in
                        await self?.googleAccount.refreshSessionStatus()
                    }
                }
            }
        } else if didChange {
            tabs[idx] = tab
        }
    }

    public func navigationDidFail(tabID: UUID, error: Error) {
        guard !startPageTabIDs.contains(tabID) else { return }
        if let idx = tabs.firstIndex(where: { $0.id == tabID }), tabs[idx].isLoading {
            tabs[idx].isLoading = false
        }
        PrismLogCenter.record(.error, category: .browser, "Navigation failed: \(error.localizedDescription)")
        showToast(error.localizedDescription)
    }

    public func navigationDidRequestNewTab(url: URL, isIncognito: Bool) {
        createTab(url: url, isIncognito: isIncognito, activate: true)
    }

    public func navigationDidRequestPopup(_ session: BrowserPopupSession) {
        activePopupSession?.teardown()
        activePopupSession = session
        presentSheet(.popup(session))
    }

    public func navigationDidClosePopup(webView: WKWebView) {
        if let session = activePopupSession, session.webView === webView {
            session.teardown()
            activePopupSession = nil
            if case .popup(let activeSession) = activeSheet, activeSession.id == session.id {
                activeSheet = nil
            }
            Task { @MainActor [weak self] in
                await self?.googleAccount.refreshSessionStatus()
            }
        }
    }

    public func navigationDidBlockPopup(tabID: UUID) {
        blockedPopupsCount += 1
        showToast("Blocked pop-up window")
    }

    public func navigationDidRequestDialog(_ dialog: BrowserDialogRequest) {
        if let existing = activeDialog, existing.id != dialog.id {
            existing.cancel()
        }
        activeDialog = dialog
    }

    public func navigationDidInterceptDownload(
        tabID: UUID,
        url: URL,
        suggestedFilename: String?,
        mimeType: String?,
        sessionContext: BrowserSessionContext
    ) {
        let filename = suggestedFilename ?? url.lastPathComponent
        guard let downloadCoordinator else {
            showToast("Queued download handoff for \(filename)")
            onDownloadEnqueuedToast?(filename)
            return
        }
        Task { @MainActor [weak self] in
            do {
                _ = try await downloadCoordinator.enqueueHTTPDownload(
                    url: url,
                    sessionContext: sessionContext,
                    preferredEngine: nil,
                    connectionLimit: nil,
                    bandwidthLimitBytesPerSec: nil
                )
                self?.showToast("Downloading \(filename)…")
                self?.onDownloadEnqueuedToast?(filename)
            } catch {
                PrismLogCenter.record(.error, category: .browser, "Download handoff failed: \(error.localizedDescription)")
                self?.showToast("Download failed: \(error.localizedDescription)")
            }
        }
    }

    public func navigationDidRecoverFromContentProcessTermination(tabID: UUID) {
        PrismLogCenter.record(.warning, category: .browser, "WebKit content process terminated; recovering tab")
        showToast("Recovered webpage after WebKit process restart.")
    }

    // MARK: - SwiftData & Persistence Helpers

    private func recordHistoryVisit(url: URL, title: String) {
        guard let modelContext, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return }
        let urlString = url.absoluteString
        let host = url.host?.lowercased() ?? ""
        let descriptor = FetchDescriptor<HistoryRecord>(
            predicate: #Predicate { $0.urlString == urlString }
        )
        if let existing = try? modelContext.fetch(descriptor).first {
            existing.visitedAt = .now
            existing.visitCount += 1
            if !title.isEmpty { existing.title = title }
        } else {
            let entry = HistoryRecord(title: title.isEmpty ? host : title, urlString: urlString, host: host)
            modelContext.insert(entry)
        }
        try? modelContext.save()
    }

    private func loadSitePreferencesFromSwiftData() {
        guard let modelContext else { return }
        let descriptor = FetchDescriptor<SitePreferenceRecord>()
        guard let records = try? modelContext.fetch(descriptor) else { return }
        allowlistedHosts = Set(records.filter { !$0.adBlockEnabled }.map(\.host))
    }

    private func applySitePreferencesIfPresent(for host: String?, to tabID: UUID, webView: WKWebView) {
        guard let host, !host.isEmpty else { return }
        let effectiveAllowlist = effectiveAllowlistedHosts
        let enabledLists = settings.enabledAdBlockSourceLists
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.webViewPool.applyAdBlockRules(
                to: tabID,
                siteHost: host,
                allowlistedHosts: effectiveAllowlist,
                enabledSourceLists: enabledLists,
                reloadAfter: false
            )
        }

        guard let modelContext else { return }
        let descriptor = FetchDescriptor<SitePreferenceRecord>(
            predicate: #Predicate { $0.host == host }
        )
        if let pref = try? modelContext.fetch(descriptor).first {
            if let idx = tabs.firstIndex(where: { $0.id == tabID }) {
                tabs[idx].darkModeOverride = pref.darkModeEnabled
            }
            let effectiveDarkMode = pref.darkModeEnabled ?? globalDarkModeEnabled
            webViewPool.applyDarkMode(effectiveDarkMode, to: tabID)
            let desiredUA = pref.preferDesktopUserAgent
                ? BrowserEngineDefaults.desktopUserAgent
                : BrowserEngineDefaults.mobileUserAgent
            if webView.customUserAgent != desiredUA {
                webView.customUserAgent = desiredUA
            }
        }
    }

    private func upsertSitePreference(host: String, mutate: (SitePreferenceRecord) -> Void) {
        guard let modelContext else { return }
        let normalized = host.lowercased()
        let descriptor = FetchDescriptor<SitePreferenceRecord>(
            predicate: #Predicate { $0.host == normalized }
        )
        let record: SitePreferenceRecord
        if let existing = try? modelContext.fetch(descriptor).first {
            record = existing
        } else {
            record = SitePreferenceRecord(host: normalized)
            modelContext.insert(record)
        }
        mutate(record)
        record.updatedAt = .now
        try? modelContext.save()
    }

    private func persistNormalTabs(immediate: Bool = false) {
        persistTabsTask?.cancel()
        if immediate {
            persistTabsTask = nil
            let toSave = normalTabs
            if let data = try? JSONEncoder().encode(toSave) {
                UserDefaults.standard.set(data, forKey: tabsPersistenceKey)
            }
            return
        }
        persistTabsTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            let toSave = self.normalTabs
            let key = self.tabsPersistenceKey
            let encoded: Data? = await Task.detached(priority: .utility) {
                try? JSONEncoder().encode(toSave)
            }.value
            guard !Task.isCancelled else { return }
            if let encoded {
                UserDefaults.standard.set(encoded, forKey: key)
            }
        }
    }

    private static func loadPersistedTabs(key: String) -> [BrowserTabState] {
        guard let data = UserDefaults.standard.data(forKey: key),
              var decoded = try? JSONDecoder().decode([BrowserTabState].self, from: data) else {
            return []
        }
        for idx in decoded.indices where decoded[idx].isStartPage {
            decoded[idx].urlString = ""
            decoded[idx].title = decoded[idx].isIncognito ? "Private Tab" : "Start Page"
            decoded[idx].isLoading = false
            decoded[idx].estimatedProgress = 0
            decoded[idx].hasOnlySecureContent = true
        }
        return decoded
    }

    private static func isBlankURLString(_ raw: String) -> Bool {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .hasPrefix("about:blank")
    }

    private func dismissKeyboardIfNeeded() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }

    // MARK: - Extensions & DevTools Helpers

    public var activeExtensionCount: Int {
        guard let url = activeTab.currentURL else { return 0 }
        return extensionCoordinator.activeExtensions(
            for: activeTabID,
            url: url,
            isIncognito: activeTab.isIncognito,
            activeTabGrants: activeTabGrants
        ).count
    }

    public func revokeIncognitoExtensionGrants() {
        activeTabGrants.revokeAll(forTabIDs: incognitoTabs.map(\.id))
    }

    public func rebuildExtensionsOnAllLiveTabs(reloadActive: Bool = false) {
        for tab in tabs where webViewPool.existingWebView(for: tab.id) != nil {
            webViewPool.rebuildUserScripts(
                for: tab.id,
                url: tab.currentURL,
                isIncognito: tab.isIncognito,
                activeTabGrants: activeTabGrants,
                isDeveloperMode: settings.developerModeEnabled
            )
        }
        if reloadActive,
           let activeURL = activeTab.currentURL,
           let scheme = activeURL.scheme?.lowercased(),
           scheme == "http" || scheme == "https",
           let activeWV = webViewPool.existingWebView(for: activeTabID) {
            activeWV.reload()
        }
    }

    public func syncUnpackedExtensionsIfNeeded() async {
        guard settings.developerModeEnabled else { return }
        await extensionCoordinator.syncUnpackedExtensions()
    }

    public func setDeveloperModeEnabled(_ enabled: Bool) {
        settings.developerModeEnabled = enabled
        settings.save()
        webViewPool.applyDeveloperModeEnabled(enabled || settings.webInspectorEnabled)
    }

    public func setWebInspectorEnabled(_ enabled: Bool) {
        settings.webInspectorEnabled = enabled
        settings.save()
        webViewPool.applyDeveloperModeEnabled(enabled || settings.developerModeEnabled)
    }

    public func setAutoWatchUnpackedExtensions(_ enabled: Bool) {
        settings.autoWatchUnpackedExtensions = enabled
        settings.save()
    }

    public func setDevToolsPreserveLogsOnNavigate(_ enabled: Bool) {
        settings.devToolsPreserveLogsOnNavigate = enabled
        settings.save()
        devToolsStore.preserveLogsOnNavigate = enabled
    }

    // MARK: - ExtensionTabHost

    private func tabInfo(for tab: BrowserTabState, at index: Int) -> ExtensionTabInfo {
        ExtensionTabInfo(
            id: index + 1,
            windowId: 1,
            index: index,
            url: tab.urlString.isEmpty ? nil : tab.urlString,
            title: tab.title,
            active: tab.id == activeTabID,
            incognito: tab.isIncognito
        )
    }

    private func resolveTab(forNumericID tabID: Int?) -> BrowserTabState? {
        guard let tabID else { return activeTab }
        let idx = tabID - 1
        guard tabs.indices.contains(idx) else { return nil }
        return tabs[idx]
    }

    public func extensionQueryTabs(activeOnly: Bool?, urlPattern: String?) -> [ExtensionTabInfo] {
        var results: [ExtensionTabInfo] = []
        for (idx, tab) in tabs.enumerated() {
            if let activeOnly, activeOnly != (tab.id == activeTabID) {
                continue
            }
            if let urlPattern, !urlPattern.isEmpty {
                guard let url = tab.currentURL,
                      MatchPatternMatcher.matches(url: url, pattern: urlPattern) else {
                    continue
                }
            }
            results.append(tabInfo(for: tab, at: idx))
        }
        return results
    }

    public func extensionActiveTab() -> ExtensionTabInfo? {
        guard let idx = activeTabIndex else { return nil }
        return tabInfo(for: tabs[idx], at: idx)
    }

    public func extensionCreateTab(url: URL, active: Bool) -> ExtensionTabInfo? {
        createTab(url: url, isIncognito: activeTab.isIncognito, activate: active)
        guard let idx = tabs.lastIndex(where: { $0.urlString == url.absoluteString }) ?? activeTabIndex else {
            return nil
        }
        return tabInfo(for: tabs[idx], at: idx)
    }

    public func extensionUpdateTab(tabID: Int?, url: URL?, active: Bool?) -> ExtensionTabInfo? {
        guard let target = resolveTab(forNumericID: tabID) else { return nil }
        if active == true {
            selectTab(target.id)
        }
        if let url {
            if target.id == activeTabID {
                navigate(to: url)
            } else if let idx = tabs.firstIndex(where: { $0.id == target.id }) {
                startPageTabIDs.remove(target.id)
                tabs[idx].urlString = url.absoluteString
                if let wv = webViewPool.existingWebView(for: target.id) {
                    wv.load(URLRequest(url: url))
                }
            }
        }
        guard let idx = tabs.firstIndex(where: { $0.id == target.id }) else { return nil }
        return tabInfo(for: tabs[idx], at: idx)
    }

    public func extensionCloseTab(tabID: Int) -> Bool {
        guard let target = resolveTab(forNumericID: tabID) else { return false }
        closeTab(target.id)
        return true
    }

    public func extensionReloadTab(tabID: Int?) -> Bool {
        guard let target = resolveTab(forNumericID: tabID) else { return false }
        if let wv = webViewPool.existingWebView(for: target.id) {
            wv.reload()
            return true
        }
        if target.id == activeTabID {
            reloadOrStop()
            return true
        }
        return false
    }

    public func extensionExecuteScript(tabID: Int?, worldName: String, code: String) async throws -> Any? {
        guard let target = resolveTab(forNumericID: tabID),
              let wv = webViewPool.existingWebView(for: target.id) else {
            return nil
        }
        let world: WKContentWorld = (worldName == "MAIN" || worldName == "page")
            ? .page
            : WKContentWorld.world(name: worldName)
        return try await wv.callAsyncJavaScript(
            "return (function() { \(code) })();",
            arguments: [:],
            in: nil,
            contentWorld: world
        )
    }

    public func extensionInsertCSS(tabID: Int?, css: String) async throws {
        guard let target = resolveTab(forNumericID: tabID),
              let wv = webViewPool.existingWebView(for: target.id) else {
            return
        }
        let js = """
        (function(css) {
            const style = document.createElement('style');
            style.setAttribute('data-prism-ext-css', '1');
            style.textContent = css;
            (document.head || document.documentElement)?.appendChild(style);
        })(css);
        """
        _ = try await wv.callAsyncJavaScript(js, arguments: ["css": css], in: nil, contentWorld: .page)
    }

    public func extensionRemoveCSS(tabID: Int?, css: String) async throws {
        guard let target = resolveTab(forNumericID: tabID),
              let wv = webViewPool.existingWebView(for: target.id) else {
            return
        }
        let js = """
        (function(css) {
            document.querySelectorAll('style[data-prism-ext-css]').forEach(el => {
                if (el.textContent === css) el.remove();
            });
        })(css);
        """
        _ = try await wv.callAsyncJavaScript(js, arguments: ["css": css], in: nil, contentWorld: .page)
    }

    public func extensionSendMessageToTab(tabID: Int?, extensionID: String, payloadJSON: String) async throws -> Any? {
        guard let target = resolveTab(forNumericID: tabID),
              let wv = webViewPool.existingWebView(for: target.id) else {
            return nil
        }
        let world = ExtensionRuntimeCoordinator.contentWorld(for: extensionID)
        let js = """
        return (function() {
            if (typeof window.__prismDispatchRuntimeMessage === 'function') {
                return window.__prismDispatchRuntimeMessage(\(payloadJSON));
            }
            return null;
        })();
        """
        return try await wv.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: world)
    }
}
