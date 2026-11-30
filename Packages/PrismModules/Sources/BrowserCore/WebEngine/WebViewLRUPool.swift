import AdBlockEngine
import ExtensionEngine
import Foundation
import PrismCore
import UIKit
import WebKit

@MainActor
public final class WebViewLRUPool {
    private struct TabRuntimeFlags {
        var darkModeEnabled: Bool
        var mediaInterceptionEnabled: Bool
        var youTubeAdShieldEnabled: Bool
    }

    private static let flagsScriptMarker = "// __prism_runtime_flags__"

    private static let cachedYouTubeAdShieldScript: WKUserScript? = {
        guard let source = AdBlockRuleCompiler.loadYouTubeAdShieldScript() else { return nil }
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
    }()

    private static let cachedDarkModeScript: WKUserScript? = {
        guard let url = Bundle.module.url(forResource: "DarkModeInjector.user", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
    }()

    private static let cachedReadabilityScript: WKUserScript? = {
        guard let url = Bundle.module.url(forResource: "Readability", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)
    }()

    private static let cachedReaderExtractorScript: WKUserScript? = {
        guard let url = Bundle.module.url(forResource: "ReaderExtractor.user", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)
    }()

    private static let cachedDOMTranslatorScript: WKUserScript? = {
        guard let url = Bundle.module.url(forResource: "DOMTranslator.user", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)
    }()

    private static let cachedBundleUserScripts: [WKUserScript] = [
        cachedYouTubeAdShieldScript,
        cachedDarkModeScript,
        cachedReadabilityScript,
        cachedReaderExtractorScript,
        cachedDOMTranslatorScript,
    ].compactMap { $0 }

    public private(set) var maxLiveWebViews: Int
    public var configureAdditionalScripts: (@MainActor (WKUserContentController, UUID) -> Void)?
    public var extensionCoordinator: ExtensionRuntimeCoordinator?
    public var activeTabGrants: ActiveTabGrantStore?
    public private(set) var currentTopContentInset: CGFloat = 0

    private var liveWebViews: [UUID: WKWebView] = [:]
    private var coordinators: [UUID: WebViewNavigationCoordinator] = [:]
    private var tabFlags: [UUID: TabRuntimeFlags] = [:]
    private var accessOrder: [UUID] = []
    private var activeTabID: UUID?

    /// Ephemeral RAM-only caches for Incognito tabs (purged immediately on Private Vault lock)
    private var incognitoInteractionStates: [UUID: Data] = [:]
    private var incognitoSnapshots: [UUID: Data] = [:]

    private let statesDirectory: URL
    private let snapshotsDirectory: URL
    private let adBlockCompiler: AdBlockRuleCompiler
    private let trackerMonitor: TrackerShieldMonitor
    nonisolated(unsafe) private var memoryWarningObserver: NSObjectProtocol?

    public init(
        maxLiveWebViews: Int = BrowserEngineDefaults.maxLiveWebViews,
        adBlockCompiler: AdBlockRuleCompiler = .shared,
        trackerMonitor: TrackerShieldMonitor
    ) {
        self.maxLiveWebViews = max(2, min(8, maxLiveWebViews))
        self.adBlockCompiler = adBlockCompiler
        self.trackerMonitor = trackerMonitor

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.statesDirectory = caches.appendingPathComponent("TabStates", isDirectory: true)
        self.snapshotsDirectory = caches.appendingPathComponent("TabSnapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: statesDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: snapshotsDirectory, withIntermediateDirectories: true)

        self.memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evictAllInactiveOnMemoryWarning()
            }
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    public var liveTabCount: Int {
        liveWebViews.count
    }

    public func setMaxLiveWebViews(_ limit: Int, activeTabID: UUID?) {
        let clamped = max(2, min(8, limit))
        maxLiveWebViews = clamped
        if let activeTabID {
            self.activeTabID = activeTabID
        }
        while liveWebViews.count > clamped,
              let victimID = nextEvictableTabID(excluding: activeTabID ?? self.activeTabID) {
            evict(tabID: victimID, isIncognito: isTabIncognito(victimID))
        }
    }

    public func existingWebView(for tabID: UUID) -> WKWebView? {
        liveWebViews[tabID]
    }

    /// Lazily instantiates a `WKWebView` only when the tab becomes active; never preloads inactive tabs.
    public func webView(
        for tab: BrowserTabState,
        globalDarkMode: Bool,
        allowlistedHosts: Set<String>,
        settings: BrowserSettingsSnapshot = BrowserSettingsSnapshot(),
        delegate: any WebViewNavigationEventDelegate,
        autoLoadInitialURL: Bool = true
    ) -> WKWebView {
        activeTabID = tab.id

        if let existing = liveWebViews[tab.id] {
            touchLRU(tab.id)
            return existing
        }

        // Enforce strict live WebView LRU cap before creating a new instance,
        // skipping any WebView that is currently active, focused, or presenting a modal (e.g. Passwords/AutoFill).
        while liveWebViews.count >= maxLiveWebViews,
              let victimID = nextEvictableTabID(excluding: tab.id) {
            evict(tabID: victimID, isIncognito: isTabIncognito(victimID))
        }

        let initialDarkMode = tab.darkModeOverride ?? globalDarkMode
        let flags = TabRuntimeFlags(
            darkModeEnabled: initialDarkMode,
            mediaInterceptionEnabled: settings.mediaInterceptionEnabled,
            youTubeAdShieldEnabled: settings.youTubeAdShieldEnabled
        )
        tabFlags[tab.id] = flags

        let config = makeConfiguration(
            tabID: tab.id,
            isIncognito: tab.isIncognito,
            flags: flags,
            settings: settings
        )

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = true
        webView.isFindInteractionEnabled = true
        webView.isInspectable = settings.developerModeEnabled
        // Keep WebView opaque with a standard canvas so light or minimally-styled sites never render black-on-black text
        webView.isOpaque = true
        let canvasColor: UIColor = initialDarkMode
            ? UIColor(red: 14.0 / 255.0, green: 14.0 / 255.0, blue: 20.0 / 255.0, alpha: 1.0)
            : .white
        webView.backgroundColor = canvasColor
        webView.scrollView.backgroundColor = canvasColor
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic
        if currentTopContentInset > 0 {
            webView.scrollView.contentInset.top = currentTopContentInset
            webView.scrollView.verticalScrollIndicatorInsets.top = currentTopContentInset
        }
        webView.pageZoom = settings.defaultPageZoom
        webView.customUserAgent = tab.preferDesktopUserAgent
            ? BrowserEngineDefaults.desktopUserAgent
            : BrowserEngineDefaults.mobileUserAgent

        let coordinator = WebViewNavigationCoordinator(
            tabID: tab.id,
            isIncognito: tab.isIncognito,
            eventDelegate: delegate
        )
        coordinator.attach(to: webView)

        liveWebViews[tab.id] = webView
        coordinators[tab.id] = coordinator
        touchLRU(tab.id)

        // Apply offline sharded AdBlock rules asynchronously
        let siteHost = tab.currentURL?.host?.lowercased()
        let enabledLists = settings.enabledAdBlockSourceLists
        Task { @MainActor [weak self, weak webView] in
            guard let self, let webView else { return }
            await self.adBlockCompiler.apply(
                to: webView.configuration.userContentController,
                siteHost: siteHost,
                allowlistedHosts: allowlistedHosts,
                enabledSourceLists: enabledLists
            )
        }

        // Restore serialized interactionState if hibernated previously, else load current URL when requested
        if let stateData = loadInteractionState(for: tab.id, isIncognito: tab.isIncognito) {
            webView.interactionState = stateData
        } else if autoLoadInitialURL,
                  let url = tab.currentURL,
                  !url.absoluteString.lowercased().hasPrefix("about:blank") {
            webView.load(URLRequest(url: url))
        }

        return webView
    }

    public func captureSnapshotAndState(for tabID: UUID, isIncognito: Bool) async -> UIImage? {
        guard let webView = liveWebViews[tabID] else {
            return await loadSnapshotImageAsync(for: tabID, isIncognito: isIncognito)
        }

        if let data = webView.interactionState as? Data {
            saveInteractionState(data, for: tabID, isIncognito: isIncognito)
        }

        let snapConfig = WKSnapshotConfiguration()
        snapConfig.snapshotWidth = NSNumber(value: 360)
        let image: UIImage? = await withCheckedContinuation { continuation in
            webView.takeSnapshot(with: snapConfig) { snapshot, _ in
                continuation.resume(returning: snapshot)
            }
        }
        guard let image else {
            return await loadSnapshotImageAsync(for: tabID, isIncognito: isIncognito)
        }
        let resized = downscaleSnapshot(image, targetSize: CGSize(width: 360, height: 640))
        saveSnapshotImage(resized, compressionQuality: 0.72, for: tabID, isIncognito: isIncognito)
        return resized
    }

    public func loadSnapshotImage(for tabID: UUID, isIncognito: Bool) -> UIImage? {
        if isIncognito {
            guard let data = incognitoSnapshots[tabID] else { return nil }
            return UIImage(data: data)
        }
        let url = snapshotURL(for: tabID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    public func loadSnapshotImageAsync(for tabID: UUID, isIncognito: Bool) async -> UIImage? {
        if isIncognito {
            guard let data = incognitoSnapshots[tabID] else { return nil }
            return await Task.detached(priority: .userInitiated) {
                UIImage(data: data)
            }.value
        }
        let url = snapshotURL(for: tabID)
        return await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return UIImage(data: data)
        }.value
    }

    /// Hibernates a tab synchronously (persisting `interactionState`) and tears down its `WKWebView` cleanly.
    public func evict(tabID: UUID, isIncognito: Bool, skipSnapshot: Bool = false) {
        guard let candidate = liveWebViews[tabID] else { return }
        if isProtectedFromEviction(candidate) {
            return
        }
        guard let webView = liveWebViews.removeValue(forKey: tabID) else { return }
        coordinators.removeValue(forKey: tabID)?.cancelPendingDialogs()
        tabFlags.removeValue(forKey: tabID)
        accessOrder.removeAll { $0 == tabID }

        if let stateData = webView.interactionState as? Data {
            saveInteractionState(stateData, for: tabID, isIncognito: isIncognito)
        }

        // Capture best-effort snapshot only when attached to a live window to avoid UIKit off-window hierarchy warnings
        if !skipSnapshot, webView.window != nil, webView.bounds.width > 10, webView.bounds.height > 10 {
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: 360, height: 640))
            let img = renderer.image { _ in
                webView.drawHierarchy(in: CGRect(x: 0, y: 0, width: 360, height: 640), afterScreenUpdates: false)
            }
            saveSnapshotImage(img, compressionQuality: 0.68, for: tabID, isIncognito: isIncognito)
        }

        teardownWebView(webView)
    }

    public func closeTab(tabID: UUID, isIncognito: Bool) {
        if activeTabID == tabID {
            activeTabID = nil
        }
        coordinators.removeValue(forKey: tabID)?.cancelPendingDialogs()
        tabFlags.removeValue(forKey: tabID)
        if let webView = liveWebViews.removeValue(forKey: tabID) {
            teardownWebView(webView)
        }
        accessOrder.removeAll { $0 == tabID }
        trackerMonitor.removeTab(tabID)

        if isIncognito {
            incognitoInteractionStates.removeValue(forKey: tabID)
            incognitoSnapshots.removeValue(forKey: tabID)
        } else {
            let stateFile = stateURL(for: tabID)
            let snapshotFile = snapshotURL(for: tabID)
            Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(at: stateFile)
                try? FileManager.default.removeItem(at: snapshotFile)
            }
        }
    }

    public func purgeIncognitoCaches(incognitoTabIDs: [UUID]) {
        for id in incognitoTabIDs {
            if activeTabID == id {
                activeTabID = nil
            }
            coordinators.removeValue(forKey: id)?.cancelPendingDialogs()
            tabFlags.removeValue(forKey: id)
            if let webView = liveWebViews.removeValue(forKey: id) {
                teardownWebView(webView)
            }
            accessOrder.removeAll { $0 == id }
            trackerMonitor.removeTab(id)
        }
        incognitoInteractionStates.removeAll()
        incognitoSnapshots.removeAll()
    }

    public func suspendBackgroundMedia(except activeTabID: UUID?) {
        let pauseScript = "document.querySelectorAll('video, audio').forEach(m => { try { m.pause(); } catch(_) {} });"
        for (id, webView) in liveWebViews where id != activeTabID {
            webView.evaluateJavaScript(pauseScript, in: nil, in: .page) { _ in }
        }
    }

    public func suspendAllMedia() {
        suspendBackgroundMedia(except: nil)
    }

    public func applyDarkMode(_ enabled: Bool, to tabID: UUID) {
        guard let webView = liveWebViews[tabID] else { return }
        if tabFlags[tabID] != nil {
            tabFlags[tabID]?.darkModeEnabled = enabled
            rebuildFlagsScript(for: tabID, on: webView)
        }
        let canvasColor: UIColor = enabled
            ? UIColor(red: 14.0 / 255.0, green: 14.0 / 255.0, blue: 20.0 / 255.0, alpha: 1.0)
            : .white
        webView.backgroundColor = canvasColor
        webView.scrollView.backgroundColor = canvasColor
        let js = "window.__prismInitialDarkMode = \(enabled ? "true" : "false"); if (window.__prismSetDarkMode) { window.__prismSetDarkMode(\(enabled ? "true" : "false")); }"
        webView.evaluateJavaScript(js, in: nil, in: .page) { _ in }
    }

    public func applyPageZoom(_ zoom: Double) {
        let clamped = max(0.75, min(1.50, zoom))
        for webView in liveWebViews.values {
            webView.pageZoom = clamped
        }
    }

    public func applyDeveloperModeEnabled(_ enabled: Bool) {
        for webView in liveWebViews.values {
            webView.isInspectable = enabled
        }
    }

    public func rebuildUserScripts(
        for tabID: UUID,
        url: URL?,
        isIncognito: Bool,
        activeTabGrants: ActiveTabGrantStore,
        isDeveloperMode: Bool
    ) {
        guard let webView = liveWebViews[tabID], let flags = tabFlags[tabID] else { return }
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()

        controller.addUserScript(makeFlagsUserScript(for: flags))
        for script in Self.cachedBundleUserScripts {
            controller.addUserScript(script)
        }
        trackerMonitor.attach(to: controller, tabID: tabID)
        configureAdditionalScripts?(controller, tabID)
        extensionCoordinator?.applyUserScripts(
            to: controller,
            tabID: tabID,
            url: url,
            isIncognito: isIncognito,
            activeTabGrants: activeTabGrants,
            isDeveloperMode: isDeveloperMode
        )
    }

    public func broadcastExtensionStorageChanged(extensionID: String, area: String, changesJSON: String) {
        let world = ExtensionRuntimeCoordinator.contentWorld(for: extensionID)
        let escapedArea = area
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let js = "if (typeof window.__prismDispatchStorageChanged === 'function') { window.__prismDispatchStorageChanged(\(changesJSON), \"\(escapedArea)\"); }"
        for webView in liveWebViews.values {
            webView.evaluateJavaScript(js, in: nil, in: world) { _ in }
        }
    }

    public func applyJavaScriptBlocking(_ blockJS: Bool, reloadTabID: UUID?) {
        for webView in liveWebViews.values {
            webView.configuration.defaultWebpagePreferences.allowsContentJavaScript = !blockJS
        }
        if let reloadTabID {
            liveWebViews[reloadTabID]?.reload()
        }
    }

    public func applyPopupBlocking(_ blockPopups: Bool) {
        for webView in liveWebViews.values {
            webView.configuration.preferences.javaScriptCanOpenWindowsAutomatically = !blockPopups
        }
    }

    public func applyMediaInterceptionEnabled(_ enabled: Bool) {
        let js = "window.__prismMediaInterceptionEnabled = \(enabled ? "true" : "false");"
        for (tabID, webView) in liveWebViews {
            if tabFlags[tabID] != nil {
                tabFlags[tabID]?.mediaInterceptionEnabled = enabled
                rebuildFlagsScript(for: tabID, on: webView)
            }
            webView.evaluateJavaScript(js, in: nil, in: .page) { _ in }
        }
    }

    public func applyTopContentInset(_ topInset: CGFloat) {
        let clamped = max(0, topInset)
        guard abs(currentTopContentInset - clamped) >= 0.5 else { return }
        currentTopContentInset = clamped
        for webView in liveWebViews.values {
            if abs(webView.scrollView.contentInset.top - currentTopContentInset) >= 0.5 {
                webView.scrollView.contentInset.top = currentTopContentInset
                webView.scrollView.verticalScrollIndicatorInsets.top = currentTopContentInset
            }
        }
    }

    public func applyYouTubeAdShieldEnabled(_ enabled: Bool) {
        let js = "window.__prismYouTubeAdShieldEnabled = \(enabled ? "true" : "false"); if (window.__prismSyncYouTubeAdShield) { window.__prismSyncYouTubeAdShield(); }"
        for (tabID, webView) in liveWebViews {
            if tabFlags[tabID] != nil {
                tabFlags[tabID]?.youTubeAdShieldEnabled = enabled
                rebuildFlagsScript(for: tabID, on: webView)
            }
            webView.evaluateJavaScript(js, in: nil, in: .page) { _ in }
        }
    }

    public func applyAdBlockRules(
        to tabID: UUID,
        siteHost: String?,
        allowlistedHosts: Set<String>,
        enabledSourceLists: Set<String> = ["easylist", "easyprivacy"],
        reloadAfter: Bool = false
    ) async {
        guard let webView = liveWebViews[tabID] else { return }
        await adBlockCompiler.apply(
            to: webView.configuration.userContentController,
            siteHost: siteHost,
            allowlistedHosts: allowlistedHosts,
            enabledSourceLists: enabledSourceLists
        )
        if reloadAfter, liveWebViews[tabID] === webView {
            webView.reload()
        }
    }

    public func clearDiskSnapshotsAndStates() {
        let dirs = [statesDirectory, snapshotsDirectory]
        Task.detached(priority: .utility) {
            for dir in dirs {
                if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                    for file in files {
                        try? FileManager.default.removeItem(at: file)
                    }
                }
            }
        }
    }

    // MARK: - Private Setup & Teardown

    private func nextEvictableTabID(excluding protectedID: UUID?) -> UUID? {
        accessOrder.first { id in
            guard id != protectedID, id != activeTabID else { return false }
            if let webView = liveWebViews[id], isProtectedFromEviction(webView) {
                return false
            }
            return true
        }
    }

    /// Protects any `WKWebView` that currently owns keyboard focus / AutoFill first responder
    /// or whose hosting `UIViewController` is presenting a modal sheet (e.g., Passwords, Face ID, `<select>`).
    private func isProtectedFromEviction(_ webView: WKWebView) -> Bool {
        if containsFirstResponder(webView) {
            return true
        }
        if let hostVC = nearestViewController(for: webView), hostVC.presentedViewController != nil {
            return true
        }
        return false
    }

    private func containsFirstResponder(_ view: UIView) -> Bool {
        if view.isFirstResponder { return true }
        for subview in view.subviews {
            if containsFirstResponder(subview) {
                return true
            }
        }
        return false
    }

    private func nearestViewController(for view: UIView) -> UIViewController? {
        var responder: UIResponder? = view.next
        while let current = responder {
            if let vc = current as? UIViewController {
                return vc
            }
            responder = current.next
        }
        return nil
    }

    private func makeFlagsUserScript(for flags: TabRuntimeFlags) -> WKUserScript {
        WKUserScript(
            source: """
            \(Self.flagsScriptMarker)
            window.__prismInitialDarkMode = \(flags.darkModeEnabled ? "true" : "false");
            window.__prismMediaInterceptionEnabled = \(flags.mediaInterceptionEnabled ? "true" : "false");
            window.__prismYouTubeAdShieldEnabled = \(flags.youTubeAdShieldEnabled ? "true" : "false");
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        )
    }

    private func rebuildFlagsScript(for tabID: UUID, on webView: WKWebView) {
        guard let flags = tabFlags[tabID] else { return }
        let controller = webView.configuration.userContentController
        let preservedScripts = controller.userScripts.filter {
            !$0.source.hasPrefix(Self.flagsScriptMarker)
        }
        controller.removeAllUserScripts()
        controller.addUserScript(makeFlagsUserScript(for: flags))
        for script in preservedScripts {
            controller.addUserScript(script)
        }
    }

    private func makeConfiguration(
        tabID: UUID,
        isIncognito: Bool,
        flags: TabRuntimeFlags,
        settings: BrowserSettingsSnapshot
    ) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = isIncognito ? .nonPersistent() : .default()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = settings.autoPlayVideos ? [] : .all
        config.defaultWebpagePreferences.allowsContentJavaScript = !settings.blockJavaScript
        config.preferences.javaScriptCanOpenWindowsAutomatically = !settings.blockPopups

        let controller = config.userContentController

        // 1. Dark Mode + Media Interception + YouTube Ad Shield flags injected atDocumentStart in .page world
        controller.addUserScript(makeFlagsUserScript(for: flags))

        // 2. Cached immutable bundle WKUserScripts (YouTubeAdShield, DarkModeInjector, Readability, ReaderExtractor, DOMTranslator)
        for script in Self.cachedBundleUserScripts {
            controller.addUserScript(script)
        }

        // 3. Tracker telemetry isolated in .defaultClient world
        trackerMonitor.attach(to: controller, tabID: tabID)

        // 4. Extension point for MediaInterceptor (.page world cross-frame video sniffer)
        configureAdditionalScripts?(controller, tabID)

        // 5. ExtensionEngine prism-ext:// scheme handler
        if let schemeHandler = extensionCoordinator?.schemeHandler {
            config.setURLSchemeHandler(schemeHandler, forURLScheme: "prism-ext")
        }

        // 6. Attach enabled extension user scripts & prismExtBridge handlers at WebView creation
        // so tabs starting on Start Page (url == nil) immediately run matching extensions on navigation
        extensionCoordinator?.applyUserScripts(
            to: controller,
            tabID: tabID,
            url: nil,
            isIncognito: isIncognito,
            activeTabGrants: activeTabGrants ?? ActiveTabGrantStore(),
            isDeveloperMode: settings.developerModeEnabled
        )

        return config
    }

    private func teardownWebView(_ webView: WKWebView) {
        webView.endEditing(true)
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.scrollView.delegate = nil
        let controller = webView.configuration.userContentController
        adBlockCompiler.clearGeneration(for: controller)
        controller.removeAllScriptMessageHandlers(from: .page)
        controller.removeAllScriptMessageHandlers(from: .defaultClient)
        extensionCoordinator?.removeAllScriptMessageHandlers(from: controller)
        controller.removeAllScriptMessageHandlers()
        controller.removeAllUserScripts()
        controller.removeAllContentRuleLists()
        webView.removeFromSuperview()
    }

    private func evictAllInactiveOnMemoryWarning() {
        let protectedLastID = accessOrder.last
        let victims = accessOrder.filter { id in
            guard id != activeTabID, id != protectedLastID else { return false }
            if let webView = liveWebViews[id], isProtectedFromEviction(webView) {
                return false
            }
            return true
        }
        if !victims.isEmpty {
            PrismLogCenter.record(
                .warning,
                category: .browser,
                "Memory warning received: evicting \(victims.count) inactive WebView(s)"
            )
        }
        for id in victims {
            evict(tabID: id, isIncognito: isTabIncognito(id), skipSnapshot: true)
        }
    }

    private func touchLRU(_ tabID: UUID) {
        if accessOrder.last == tabID { return }
        accessOrder.removeAll { $0 == tabID }
        accessOrder.append(tabID)
    }

    private func isTabIncognito(_ tabID: UUID) -> Bool {
        guard let webView = liveWebViews[tabID] else {
            return incognitoInteractionStates[tabID] != nil || incognitoSnapshots[tabID] != nil
        }
        return !webView.configuration.websiteDataStore.isPersistent
    }

    private func stateURL(for tabID: UUID) -> URL {
        statesDirectory.appendingPathComponent("\(tabID.uuidString).bin")
    }

    private func snapshotURL(for tabID: UUID) -> URL {
        snapshotsDirectory.appendingPathComponent("\(tabID.uuidString).jpg")
    }

    private func saveInteractionState(_ data: Data, for tabID: UUID, isIncognito: Bool) {
        if isIncognito {
            incognitoInteractionStates[tabID] = data
        } else {
            let targetURL = stateURL(for: tabID)
            Task.detached(priority: .utility) {
                try? data.write(to: targetURL, options: .atomic)
            }
        }
    }

    private func loadInteractionState(for tabID: UUID, isIncognito: Bool) -> Data? {
        if isIncognito {
            return incognitoInteractionStates[tabID]
        }
        return try? Data(contentsOf: stateURL(for: tabID))
    }

    private func saveSnapshotImage(
        _ image: UIImage,
        compressionQuality: CGFloat,
        for tabID: UUID,
        isIncognito: Bool
    ) {
        if isIncognito {
            Task.detached(priority: .utility) { [weak self] in
                guard let jpeg = image.jpegData(compressionQuality: compressionQuality) else { return }
                await MainActor.run {
                    guard let self else { return }
                    if self.liveWebViews[tabID] != nil || self.incognitoInteractionStates[tabID] != nil {
                        self.incognitoSnapshots[tabID] = jpeg
                    }
                }
            }
        } else {
            let targetURL = snapshotURL(for: tabID)
            Task.detached(priority: .utility) {
                guard let jpeg = image.jpegData(compressionQuality: compressionQuality) else { return }
                try? jpeg.write(to: targetURL, options: .atomic)
            }
        }
    }

    private func downscaleSnapshot(_ image: UIImage, targetSize: CGSize) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }
}
