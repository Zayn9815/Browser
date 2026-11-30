import Foundation
import Observation
import WebKit

@Observable
@MainActor
public final class ExtensionRuntimeCoordinator {
    public static let shared = ExtensionRuntimeCoordinator()

    public private(set) var installedExtensions: [InstalledExtension] = []
    public var extensions: [InstalledExtension] { installedExtensions }
    public private(set) var lastErrorMessage: String?

    public let registryStore: ExtensionRegistryStore
    public let storageStore: ExtensionStorageStore
    public let installer: ExtensionPackageInstaller
    public let schemeHandler: ExtensionSchemeHandler
    public let messageBus: ExtensionMessageBus
    public let replyHandler: WeakExtensionReplyHandler
    public let backgroundHost: ExtensionBackgroundHost

    /// Invoked whenever the set of installed/enabled extensions or their permissions changes.
    /// `shouldReloadActiveTab` indicates whether live tabs should reload so changes take effect immediately.
    public var onExtensionsDidChange: (@MainActor (_ shouldReloadActiveTab: Bool) -> Void)?

    /// Invoked when `chrome.storage` mutates so all live tabs can receive `chrome.storage.onChanged`.
    public var onStorageChangedBroadcast: (@MainActor (_ extensionID: String, _ area: String, _ changesJSON: String) -> Void)?

    private var compiledDNRLists: [String: WKContentRuleList] = [:]
    private var attachedControllers: [ObjectIdentifier: WeakControllerRef] = [:]
    private var hasCompletedInitialLoad = false

    private struct WeakControllerRef {
        weak var controller: WKUserContentController?
    }

    public init(
        registryStore: ExtensionRegistryStore = ExtensionRegistryStore(),
        storageStore: ExtensionStorageStore = ExtensionStorageStore()
    ) {
        self.registryStore = registryStore
        self.storageStore = storageStore
        self.installer = ExtensionPackageInstaller(registryStore: registryStore)
        self.schemeHandler = ExtensionSchemeHandler(registryStore: registryStore)
        self.messageBus = ExtensionMessageBus(registryStore: registryStore, storageStore: storageStore)
        self.replyHandler = WeakExtensionReplyHandler(delegate: self.messageBus)
        self.backgroundHost = ExtensionBackgroundHost(
            schemeHandler: self.schemeHandler,
            replyHandler: self.replyHandler
        )

        self.messageBus.onRuntimeMessage = { [weak self] extensionID, payload in
            guard let self,
                  let ext = self.installedExtensions.first(where: { $0.id == extensionID })
            else {
                return nil
            }
            let json = Self.serializeJSONFragment(payload)
            return await self.backgroundHost.dispatchRuntimeMessage(to: ext, payloadJSON: json)
        }

        self.messageBus.onStorageChanged = { [weak self] extensionID, area, changes in
            guard let self else { return }
            var dict: [String: [String: Any]] = [:]
            for (key, change) in changes {
                var entry: [String: Any] = [:]
                if let oldVal = change.oldValue { entry["oldValue"] = oldVal.foundationObject }
                if let newVal = change.newValue { entry["newValue"] = newVal.foundationObject }
                dict[key] = entry
            }
            let json = Self.serializeJSONFragment(dict)
            self.onStorageChangedBroadcast?(extensionID, area.rawValue, json)
        }
    }

    public func setTabHost(_ tabHost: (any ExtensionTabHost)?) {
        messageBus.setTabHost(tabHost)
    }

    public func loadExtensions() async {
        do {
            let previous = installedExtensions
            let loaded = try await registryStore.loadAll()
            installedExtensions = loaded
            await recompileEnabledDNRRuleLists()
            let isFirstLoadWithExtensions = !hasCompletedInitialLoad && loaded.contains(where: \.isEnabled)
            hasCompletedInitialLoad = true
            let didChange = previous != loaded
            reapplyToAllControllers(shouldReloadActiveTab: isFirstLoadWithExtensions || didChange)
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    @discardableResult
    public func installPackage(at url: URL) async throws -> InstalledExtension {
        var record = try await installer.installPackage(at: url)
        if record.kind == .webExtension, let manifest = record.manifest {
            let rootURL = URL(fileURLWithPath: record.rootDirectoryPath, isDirectory: true)
            if let (ruleList, count) = try? await ExtensionDNRCompiler.compileAndCache(
                extensionID: record.id,
                manifest: manifest,
                extensionRootURL: rootURL
            ), let ruleList {
                compiledDNRLists[record.id] = ruleList
                record.dnrRuleCount = count
                try await registryStore.upsert(record)
            }
        }
        installedExtensions = try await registryStore.loadAll()
        reapplyToAllControllers(shouldReloadActiveTab: true)
        return record
    }

    public func setEnabled(_ enabled: Bool, extensionID: String) async throws {
        _ = try await registryStore.setEnabled(enabled, id: extensionID)
        if !enabled {
            backgroundHost.suspend(extensionID: extensionID)
            compiledDNRLists.removeValue(forKey: extensionID)
        } else if let ext = try await registryStore.extension(withID: extensionID),
                  let manifest = ext.manifest {
            let rootURL = URL(fileURLWithPath: ext.rootDirectoryPath, isDirectory: true)
            if let (ruleList, _) = try? await ExtensionDNRCompiler.compileAndCache(
                extensionID: ext.id,
                manifest: manifest,
                extensionRootURL: rootURL
            ), let ruleList {
                compiledDNRLists[ext.id] = ruleList
            }
        }
        installedExtensions = try await registryStore.loadAll()
        reapplyToAllControllers(shouldReloadActiveTab: true)
    }

    public func uninstall(extensionID: String) async throws {
        backgroundHost.suspend(extensionID: extensionID)
        compiledDNRLists.removeValue(forKey: extensionID)
        await ExtensionDNRCompiler.removeCachedRuleList(for: extensionID)

        if let ext = try await registryStore.extension(withID: extensionID) {
            let rootURL = URL(fileURLWithPath: ext.rootDirectoryPath, isDirectory: true)
            try? FileManager.default.removeItem(at: rootURL)
        }
        try? await storageStore.deleteAllStorage(forExtensionID: extensionID)
        try await registryStore.remove(id: extensionID)
        installedExtensions = try await registryStore.loadAll()
        reapplyToAllControllers(shouldReloadActiveTab: true)
    }

    // MARK: - View & BrowserCore Bridge Methods

    public func setEnabled(_ enabled: Bool, for extensionID: String) {
        if let idx = installedExtensions.firstIndex(where: { $0.id == extensionID }) {
            installedExtensions[idx].isEnabled = enabled
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.setEnabled(enabled, extensionID: extensionID)
            } catch {
                self.lastErrorMessage = error.localizedDescription
            }
        }
    }

    public func setAllowInIncognito(_ allow: Bool, for extensionID: String) {
        if let idx = installedExtensions.firstIndex(where: { $0.id == extensionID }) {
            installedExtensions[idx].allowInIncognito = allow
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.registryStore.setAllowInIncognito(allow, id: extensionID)
                self.installedExtensions = try await self.registryStore.loadAll()
                self.reapplyToAllControllers(shouldReloadActiveTab: true)
            } catch {
                self.lastErrorMessage = error.localizedDescription
            }
        }
    }

    public func setHostAccessMode(_ mode: HostAccessMode, for extensionID: String) {
        if let idx = installedExtensions.firstIndex(where: { $0.id == extensionID }) {
            installedExtensions[idx].hostAccessMode = mode
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.registryStore.setHostAccessMode(mode, id: extensionID)
                self.installedExtensions = try await self.registryStore.loadAll()
                self.reapplyToAllControllers(shouldReloadActiveTab: true)
            } catch {
                self.lastErrorMessage = error.localizedDescription
            }
        }
    }

    @discardableResult
    public func install(from url: URL) async throws -> InstalledExtension {
        if url.isFileURL {
            return try await installPackage(at: url)
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ExtensionEngineError.externalFetchFailed(url: url.absoluteString, detail: "HTTP \(http.statusCode)")
        }
        let filename = url.lastPathComponent.isEmpty ? "extension.user.js" : url.lastPathComponent
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString)-\(filename)")
        try data.write(to: tempURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempURL) }
        return try await installPackage(at: tempURL)
    }

    public func activeExtensions(
        for tabID: UUID,
        url: URL,
        isIncognito: Bool,
        activeTabGrants: ActiveTabGrantStore
    ) -> [InstalledExtension] {
        installedExtensions.filter { ext in
            guard ext.isEnabled else { return false }
            guard ExtensionInjectionGate.isAllowed(
                url: url,
                isIncognito: isIncognito,
                allowInIncognito: ext.allowInIncognito
            ) else {
                return false
            }
            let hasGrant = activeTabGrants.hasGrant(extensionID: ext.id, tabID: tabID, url: url)
            let result = HostPermissionEvaluator.evaluate(
                url: url,
                hostAccessMode: ext.hostAccessMode,
                matchPatterns: ext.matchPatterns,
                excludePatterns: ext.excludePatterns,
                activeTabGranted: hasGrant
            )
            return result.isAllowed
        }
    }

    public func syncUnpackedExtensions() async {
        await loadExtensions()
    }

    /// Configures a `WKWebViewConfiguration` for an extension popup page (`prism-ext://<id>/popup.html`)
    /// so `chrome.storage`, `chrome.tabs`, `chrome.runtime`, and `chrome.scripting` work inside popups.
    public func configurePopupWebViewConfiguration(_ config: WKWebViewConfiguration, for extensionID: String) {
        config.setURLSchemeHandler(schemeHandler, forURLScheme: ExtensionSchemeHandler.scheme)
        let controller = config.userContentController
        let world = WKContentWorld.page
        controller.removeScriptMessageHandler(forName: ExtensionMessageBus.handlerName, contentWorld: world)
        controller.addScriptMessageHandler(replyHandler, contentWorld: world, name: ExtensionMessageBus.handlerName)

        if let bridgeTemplate = Self.loadBundledScript(named: "PrismWebExtBridge") {
            let ext = installedExtensions.first(where: { $0.id == extensionID })
            let manifestJSON = ext.flatMap(Self.serializedManifestJSON(for:)) ?? "{}"
            let wrappedBridge = """
            window.__PRISM_EXTENSION_ID__ = \(Self.jsStringLiteral(extensionID));
            window.__PRISM_EXTENSION_MANIFEST__ = \(manifestJSON);
            \(bridgeTemplate)
            """
            controller.addUserScript(
                WKUserScript(source: wrappedBridge, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
            )
        }
    }

    public func applyUserScripts(
        to controller: WKUserContentController,
        tabID: UUID,
        url: URL?,
        isIncognito: Bool,
        activeTabGrants: ActiveTabGrantStore,
        isDeveloperMode: Bool
    ) {
        let key = ObjectIdentifier(controller)
        attachedControllers[key] = WeakControllerRef(controller: controller)

        // Clean stale extension message handlers across known extension worlds without touching .page/.defaultClient
        for ext in installedExtensions {
            let world = Self.contentWorld(for: ext.id)
            controller.removeScriptMessageHandler(forName: ExtensionMessageBus.handlerName, contentWorld: world)
        }

        // Inject ALL enabled extensions permitted for this tab's incognito mode.
        // Do NOT filter out extensions by provisional `url` here (which is `nil` on Start Page or stale during redirects).
        // Instead, each injected script carries a runtime JS URL matcher + ExtensionInjectionGate guard so
        // Start Page -> navigation, HTTP redirects, and SPA navigations always execute matching extensions.
        let eligible = installedExtensions.filter { ext in
            guard ext.isEnabled else { return false }
            guard !isIncognito || ext.allowInIncognito else { return false }
            if ext.hostAccessMode == .onClick {
                if let url {
                    return activeTabGrants.hasGrant(extensionID: ext.id, tabID: tabID, url: url)
                }
                return activeTabGrants.activeGrants.contains { $0.extensionID == ext.id && $0.tabID == tabID }
            }
            return true
        }

        let bridgeTemplate = Self.loadBundledScript(named: "PrismWebExtBridge")
        let styleInjectorTemplate = Self.loadBundledScript(named: "PrismUserStyleInjector")

        for ext in eligible {
            let world = Self.contentWorld(for: ext.id)
            controller.removeScriptMessageHandler(forName: ExtensionMessageBus.handlerName, contentWorld: world)
            controller.addScriptMessageHandler(replyHandler, contentWorld: world, name: ExtensionMessageBus.handlerName)

            if let list = compiledDNRLists[ext.id] {
                controller.add(list)
            }

            let allowedOrigins: [String]
            if ext.hostAccessMode == .onClick {
                allowedOrigins = activeTabGrants.activeGrants
                    .filter { $0.extensionID == ext.id && $0.tabID == tabID }
                    .map(\.origin)
            } else {
                allowedOrigins = []
            }

            switch ext.kind {
            case .webExtension:
                injectWebExtension(
                    ext,
                    into: controller,
                    world: world,
                    bridgeTemplate: bridgeTemplate,
                    styleInjectorTemplate: styleInjectorTemplate,
                    allowedOrigins: allowedOrigins
                )
            case .userScript:
                injectUserScript(
                    ext,
                    into: controller,
                    world: world,
                    bridgeTemplate: bridgeTemplate,
                    allowedOrigins: allowedOrigins
                )
            case .userStyle:
                injectUserStyle(
                    ext,
                    into: controller,
                    world: world,
                    styleInjectorTemplate: styleInjectorTemplate,
                    allowedOrigins: allowedOrigins
                )
            }
        }
    }

    public func removeAllScriptMessageHandlers(from controller: WKUserContentController) {
        for ext in installedExtensions {
            let world = Self.contentWorld(for: ext.id)
            controller.removeAllScriptMessageHandlers(from: world)
        }
        let key = ObjectIdentifier(controller)
        attachedControllers.removeValue(forKey: key)
    }

    public static func contentWorld(for extensionID: String) -> WKContentWorld {
        WKContentWorld.world(name: "prism.ext.\(extensionID)")
    }

    public func configure(configuration: WKWebViewConfiguration) {
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: ExtensionSchemeHandler.scheme)
        attach(to: configuration.userContentController)
    }

    public func attach(to userContentController: WKUserContentController) {
        let key = ObjectIdentifier(userContentController)
        attachedControllers[key] = WeakControllerRef(controller: userContentController)
        applyAllEnabledExtensions(to: userContentController)
    }

    public func detach(from userContentController: WKUserContentController) {
        let key = ObjectIdentifier(userContentController)
        attachedControllers.removeValue(forKey: key)
        removeAllScriptMessageHandlers(from: userContentController)
        for list in compiledDNRLists.values {
            userContentController.remove(list)
        }
    }

    public func applyAllEnabledExtensions(to controller: WKUserContentController) {
        for ext in installedExtensions {
            let world = Self.contentWorld(for: ext.id)
            controller.removeScriptMessageHandler(forName: ExtensionMessageBus.handlerName, contentWorld: world)
        }
        controller.removeAllUserScripts()
        for list in compiledDNRLists.values {
            controller.remove(list)
        }

        let bridgeTemplate = Self.loadBundledScript(named: "PrismWebExtBridge")
        let styleInjectorTemplate = Self.loadBundledScript(named: "PrismUserStyleInjector")

        for ext in installedExtensions where ext.isEnabled {
            let world = Self.contentWorld(for: ext.id)
            controller.addScriptMessageHandler(replyHandler, contentWorld: world, name: ExtensionMessageBus.handlerName)

            if let list = compiledDNRLists[ext.id] {
                controller.add(list)
            }

            switch ext.kind {
            case .webExtension:
                injectWebExtension(
                    ext,
                    into: controller,
                    world: world,
                    bridgeTemplate: bridgeTemplate,
                    styleInjectorTemplate: styleInjectorTemplate,
                    allowedOrigins: []
                )
            case .userScript:
                injectUserScript(
                    ext,
                    into: controller,
                    world: world,
                    bridgeTemplate: bridgeTemplate,
                    allowedOrigins: []
                )
            case .userStyle:
                injectUserStyle(
                    ext,
                    into: controller,
                    world: world,
                    styleInjectorTemplate: styleInjectorTemplate,
                    allowedOrigins: []
                )
            }
        }
    }

    // MARK: - Per-Kind Injection

    private func injectWebExtension(
        _ ext: InstalledExtension,
        into controller: WKUserContentController,
        world: WKContentWorld,
        bridgeTemplate: String?,
        styleInjectorTemplate: String?,
        allowedOrigins: [String]
    ) {
        guard let manifest = ext.manifest,
              let contentScripts = manifest.contentScripts,
              !contentScripts.isEmpty
        else {
            return
        }

        let rootURL = URL(fileURLWithPath: ext.rootDirectoryPath, isDirectory: true)
        if let bridgeTemplate {
            let manifestJSON = Self.serializedManifestJSON(for: ext) ?? "{}"
            let wrappedBridge = """
            window.__PRISM_EXTENSION_ID__ = \(Self.jsStringLiteral(ext.id));
            window.__PRISM_EXTENSION_MANIFEST__ = \(manifestJSON);
            \(bridgeTemplate)
            """
            controller.addUserScript(
                WKUserScript(source: wrappedBridge, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
            )
        }

        for cs in contentScripts {
            let injectionTime: WKUserScriptInjectionTime = (cs.resolvedRunAt == .documentStart) ? .atDocumentStart : .atDocumentEnd
            let mainFrameOnly = !(cs.allFrames ?? false)
            let targetWorld: WKContentWorld = (cs.world?.uppercased() == "MAIN") ? .page : world

            if let cssFiles = cs.css, !cssFiles.isEmpty, let styleInjectorTemplate {
                var combinedCSS = ""
                for cssPath in cssFiles {
                    let clean = Self.normalizeRelativePath(cssPath)
                    guard !clean.isEmpty, !clean.contains("..") else { continue }
                    if let css = try? String(contentsOf: rootURL.appendingPathComponent(clean), encoding: .utf8) {
                        combinedCSS += css + "\n"
                    }
                }
                if !combinedCSS.isEmpty {
                    let guarded = Self.wrapWithURLMatcher(
                        code: "\(styleInjectorTemplate)\nwindow.__prismInjectUserStyle(\(Self.jsStringLiteral(ext.id)), \(Self.jsStringLiteral(combinedCSS)));",
                        matches: cs.matches,
                        excludeMatches: cs.excludeMatches ?? [],
                        includeGlobs: cs.includeGlobs ?? [],
                        excludeGlobs: cs.excludeGlobs ?? [],
                        allowedOrigins: allowedOrigins
                    )
                    controller.addUserScript(
                        WKUserScript(source: guarded, injectionTime: .atDocumentStart, forMainFrameOnly: mainFrameOnly, in: world)
                    )
                }
            }

            if let jsFiles = cs.js, !jsFiles.isEmpty {
                var combinedJS = ""
                for jsPath in jsFiles {
                    let clean = Self.normalizeRelativePath(jsPath)
                    guard !clean.isEmpty, !clean.contains("..") else { continue }
                    if let js = try? String(contentsOf: rootURL.appendingPathComponent(clean), encoding: .utf8) {
                        combinedJS += js + "\n"
                    }
                }
                if !combinedJS.isEmpty {
                    let guarded = Self.wrapWithURLMatcher(
                        code: combinedJS,
                        matches: cs.matches,
                        excludeMatches: cs.excludeMatches ?? [],
                        includeGlobs: cs.includeGlobs ?? [],
                        excludeGlobs: cs.excludeGlobs ?? [],
                        allowedOrigins: allowedOrigins
                    )
                    controller.addUserScript(
                        WKUserScript(source: guarded, injectionTime: injectionTime, forMainFrameOnly: mainFrameOnly, in: targetWorld)
                    )
                }
            }
        }
    }

    private func injectUserScript(
        _ ext: InstalledExtension,
        into controller: WKUserContentController,
        world: WKContentWorld,
        bridgeTemplate: String?,
        allowedOrigins: [String]
    ) {
        guard let meta = ext.userScript else { return }
        let rootURL = URL(fileURLWithPath: ext.rootDirectoryPath, isDirectory: true)
        let cleanScriptName = Self.normalizeRelativePath(meta.scriptFileName)
        guard let scriptSource = try? String(contentsOf: rootURL.appendingPathComponent(cleanScriptName), encoding: .utf8) else {
            return
        }

        if let bridgeTemplate {
            let gmInfoDict: [String: Any] = [
                "scriptHandler": "PrismDM",
                "version": "1.0.0",
                "script": [
                    "name": meta.name,
                    "version": meta.version,
                    "namespace": meta.namespace ?? "",
                    "description": meta.description ?? "",
                    "matches": meta.matches,
                    "includes": meta.includes,
                    "excludes": meta.excludes,
                    "grant": meta.grants,
                ],
            ]
            let gmInfoJSON = Self.serializeJSONFragment(gmInfoDict)
            let wrappedBridge = """
            window.__PRISM_EXTENSION_ID__ = \(Self.jsStringLiteral(ext.id));
            window.__PRISM_GM_INFO__ = \(gmInfoJSON);
            \(bridgeTemplate)
            """
            controller.addUserScript(
                WKUserScript(source: wrappedBridge, injectionTime: .atDocumentStart, forMainFrameOnly: meta.noFrames, in: world)
            )
        }

        var fullSource = ""
        for req in meta.requires {
            if let local = req.localFileName {
                let cleanLocal = Self.normalizeRelativePath(local)
                if let reqCode = try? String(contentsOf: rootURL.appendingPathComponent(cleanLocal), encoding: .utf8) {
                    fullSource += reqCode + "\n"
                }
            }
        }
        fullSource += scriptSource

        let patterns = meta.matches + meta.includes
        let excludes = meta.excludeMatches + meta.excludes
        let guarded = Self.wrapWithURLMatcher(
            code: fullSource,
            matches: patterns,
            excludeMatches: excludes,
            includeGlobs: [],
            excludeGlobs: [],
            allowedOrigins: allowedOrigins
        )
        let injectionTime: WKUserScriptInjectionTime = (meta.runAt == .documentStart) ? .atDocumentStart : .atDocumentEnd

        controller.addUserScript(
            WKUserScript(source: guarded, injectionTime: injectionTime, forMainFrameOnly: meta.noFrames, in: world)
        )
    }

    private func injectUserStyle(
        _ ext: InstalledExtension,
        into controller: WKUserContentController,
        world: WKContentWorld,
        styleInjectorTemplate: String?,
        allowedOrigins: [String]
    ) {
        guard let meta = ext.userStyle, let styleInjectorTemplate else { return }
        for (idx, section) in meta.sections.enumerated() {
            let conditionJS = Self.userStyleConditionJS(section: section)
            let body = """
            \(styleInjectorTemplate)
            if (\(conditionJS)) {
                window.__prismInjectUserStyle(\(Self.jsStringLiteral("\(ext.id)_\(idx)")), \(Self.jsStringLiteral(section.css)));
            }
            """
            let guarded = Self.wrapWithURLMatcher(
                code: body,
                matches: ["<all_urls>"],
                excludeMatches: [],
                includeGlobs: [],
                excludeGlobs: [],
                allowedOrigins: allowedOrigins
            )
            controller.addUserScript(
                WKUserScript(source: guarded, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
            )
        }
    }

    // MARK: - Helpers

    private func recompileEnabledDNRRuleLists() async {
        compiledDNRLists.removeAll()
        for ext in installedExtensions where ext.isEnabled && ext.kind == .webExtension {
            guard let manifest = ext.manifest else { continue }
            let rootURL = URL(fileURLWithPath: ext.rootDirectoryPath, isDirectory: true)
            if let (ruleList, _) = try? await ExtensionDNRCompiler.compileAndCache(
                extensionID: ext.id,
                manifest: manifest,
                extensionRootURL: rootURL
            ), let ruleList {
                compiledDNRLists[ext.id] = ruleList
            }
        }
    }

    private func reapplyToAllControllers(shouldReloadActiveTab: Bool = false) {
        attachedControllers = attachedControllers.filter { $0.value.controller != nil }
        if let onExtensionsDidChange {
            // Let BrowserStore / WebViewLRUPool cleanly rebuild all live WebViews while preserving
            // built-in browser scripts (DarkMode, YouTubeAdShield, TrackerShield, MediaInterceptor).
            onExtensionsDidChange(shouldReloadActiveTab)
            return
        }
        for ref in attachedControllers.values {
            if let controller = ref.controller {
                applyAllEnabledExtensions(to: controller)
            }
        }
    }

    private static func loadBundledScript(named name: String) -> String? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "js") else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    private static func normalizeRelativePath(_ rawPath: String) -> String {
        var cleaned = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        while cleaned.hasPrefix("./") {
            cleaned = String(cleaned.dropFirst(2))
        }
        while cleaned.hasPrefix("/") {
            cleaned = String(cleaned.dropFirst())
        }
        return cleaned
    }

    private static func serializedManifestJSON(for ext: InstalledExtension) -> String? {
        if let manifest = ext.manifest,
           let data = try? JSONEncoder().encode(manifest),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        let fallback: [String: Any] = [
            "manifest_version": 3,
            "name": ext.name,
            "version": ext.version,
            "description": ext.description,
        ]
        return serializeJSONFragment(fallback)
    }

    private static func serializeJSONFragment(_ value: Any) -> String {
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        if let data = try? JSONSerialization.data(withJSONObject: [value]),
           let str = String(data: data, encoding: .utf8),
           str.count >= 2 {
            return String(str.dropFirst().dropLast())
        }
        return "null"
    }

    private static func jsStringLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let json = String(data: data, encoding: .utf8),
              json.count >= 2
        else {
            return "\"\""
        }
        return String(json.dropFirst().dropLast())
    }

    private static func wrapWithURLMatcher(
        code: String,
        matches: [String],
        excludeMatches: [String],
        includeGlobs: [String] = [],
        excludeGlobs: [String] = [],
        allowedOrigins: [String] = []
    ) -> String {
        let matchesJSON = (try? String(data: JSONEncoder().encode(matches), encoding: .utf8)) ?? "[]"
        let excludesJSON = (try? String(data: JSONEncoder().encode(excludeMatches), encoding: .utf8)) ?? "[]"
        let includeGlobsJSON = (try? String(data: JSONEncoder().encode(includeGlobs), encoding: .utf8)) ?? "[]"
        let excludeGlobsJSON = (try? String(data: JSONEncoder().encode(excludeGlobs), encoding: .utf8)) ?? "[]"
        let allowedOriginsJSON = (try? String(data: JSONEncoder().encode(allowedOrigins), encoding: .utf8)) ?? "[]"
        let protectedHostsJSON = (try? String(data: JSONEncoder().encode(Array(ExtensionInjectionGate.protectedAuthHosts)), encoding: .utf8)) ?? "[]"

        return """
        (function() {
            const __loc = window.location;
            const __href = String((__loc && __loc.href) || "");
            const __proto = String((__loc && __loc.protocol) || "").toLowerCase();
            const __host = String((__loc && __loc.hostname) || "").toLowerCase();
            const __origin = String((__loc && __loc.origin) || "").toLowerCase();
            const __pathAndSearch = (String((__loc && __loc.pathname) || "/") || "/") + String((__loc && __loc.search) || "");

            // Fail-closed ExtensionInjectionGate enforcement at runtime
            if ((__proto !== "http:" && __proto !== "https:") || !__host) return;
            const __protectedHosts = \(protectedHostsJSON);
            if (__protectedHosts.some(function(h) { return __host === h || __host.endsWith("." + h); })) return;

            const __allowedOrigins = \(allowedOriginsJSON);
            if (__allowedOrigins.length > 0 && !__allowedOrigins.includes(__origin)) return;

            const __matches = \(matchesJSON);
            const __excludes = \(excludesJSON);
            const __includeGlobs = \(includeGlobsJSON);
            const __excludeGlobs = \(excludeGlobsJSON);

            function __escapeRegex(s) {
                return s.replace(/[.+?^${}()|[\\]\\\\]/g, "\\\\$&");
            }
            function __simpleGlob(pattern, text) {
                if (pattern === "*" || pattern === "/*") return true;
                const reStr = "^" + __escapeRegex(pattern).replace(/\\\\\\*/g, ".*").replace(/\\*/g, ".*").replace(/\\\\\\?/g, ".") + "$";
                try { return new RegExp(reStr, "i").test(text); } catch (_) { return false; }
            }
            function __matchPattern(rawPattern) {
                const pattern = String(rawPattern || "").trim();
                if (!pattern) return false;
                if (pattern === "<all_urls>" || pattern === "*") return true;
                if (pattern.startsWith("/") && pattern.endsWith("/") && pattern.length >= 2) {
                    try { return new RegExp(pattern.slice(1, -1), "i").test(__href); } catch (_) { return false; }
                }
                const sepIdx = pattern.indexOf("://");
                if (sepIdx === -1) {
                    return __simpleGlob(pattern, __href);
                }
                const schemePat = pattern.slice(0, sepIdx).toLowerCase();
                if (schemePat !== "*" && (schemePat + ":") !== __proto) return false;
                const rest = pattern.slice(sepIdx + 3);
                const slashIdx = rest.indexOf("/");
                const hostPat = (slashIdx === -1 ? rest : rest.slice(0, slashIdx)).toLowerCase();
                const pathPat = slashIdx === -1 ? "/*" : rest.slice(slashIdx);

                if (hostPat !== "*") {
                    if (hostPat.startsWith("*.")) {
                        const base = hostPat.slice(2);
                        if (__host !== base && !__host.endsWith("." + base)) return false;
                    } else if (__host !== hostPat) {
                        return false;
                    }
                }
                return __simpleGlob(pathPat, __pathAndSearch);
            }

            if (__excludes.some(__matchPattern)) return;
            if (__excludeGlobs.some(function(g) { return __simpleGlob(g, __href); })) return;
            if (__matches.length > 0 && !__matches.some(__matchPattern)) return;
            if (__includeGlobs.length > 0 && !__includeGlobs.some(function(g) { return __simpleGlob(g, __href); })) return;

            \(code)
        })();
        """
    }

    private static func userStyleConditionJS(section: UserStyleSection) -> String {
        if section.isGlobal {
            return "true"
        }
        let urlsJSON = (try? String(data: JSONEncoder().encode(section.urls), encoding: .utf8)) ?? "[]"
        let prefixesJSON = (try? String(data: JSONEncoder().encode(section.urlPrefixes), encoding: .utf8)) ?? "[]"
        let domainsJSON = (try? String(data: JSONEncoder().encode(section.domains), encoding: .utf8)) ?? "[]"
        let regexpsJSON = (try? String(data: JSONEncoder().encode(section.regexps), encoding: .utf8)) ?? "[]"
        return """
        (function() {
            const href = String(window.location && window.location.href || "");
            const host = String(window.location && window.location.hostname || "").toLowerCase();
            if (\(urlsJSON).includes(href)) return true;
            if (\(prefixesJSON).some(p => href.startsWith(p))) return true;
            if (\(domainsJSON).some(d => { const n = d.toLowerCase(); return host === n || host.endsWith("." + n); })) return true;
            if (\(regexpsJSON).some(r => { try { return new RegExp(r).test(href); } catch (_) { return false; } })) return true;
            return false;
        })()
        """
    }
}
