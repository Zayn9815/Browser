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

    private var compiledDNRLists: [String: WKContentRuleList] = [:]
    private var attachedControllers: [ObjectIdentifier: WeakControllerRef] = [:]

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
                  let ext = self.installedExtensions.first(where: { $0.id == extensionID }),
                  let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8)
            else {
                return nil
            }
            return await self.backgroundHost.dispatchRuntimeMessage(to: ext, payloadJSON: json)
        }
    }

    public func setTabHost(_ tabHost: (any ExtensionTabHost)?) {
        messageBus.setTabHost(tabHost)
    }

    public func loadExtensions() async {
        do {
            let loaded = try await registryStore.loadAll()
            installedExtensions = loaded
            await recompileEnabledDNRRuleLists()
            reapplyToAllControllers()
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
        reapplyToAllControllers()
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
        reapplyToAllControllers()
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
        reapplyToAllControllers()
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
                self.reapplyToAllControllers()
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
                self.reapplyToAllControllers()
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

        let eligible: [InstalledExtension]
        if let url {
            eligible = activeExtensions(
                for: tabID,
                url: url,
                isIncognito: isIncognito,
                activeTabGrants: activeTabGrants
            )
        } else {
            eligible = installedExtensions.filter { $0.isEnabled && (!isIncognito || $0.allowInIncognito) }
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

            switch ext.kind {
            case .webExtension:
                injectWebExtension(ext, into: controller, world: world, bridgeTemplate: bridgeTemplate, styleInjectorTemplate: styleInjectorTemplate)
            case .userScript:
                injectUserScript(ext, into: controller, world: world, bridgeTemplate: bridgeTemplate)
            case .userStyle:
                injectUserStyle(ext, into: controller, world: world, styleInjectorTemplate: styleInjectorTemplate)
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
        userContentController.removeAllScriptMessageHandlers()
        userContentController.removeAllUserScripts()
        for list in compiledDNRLists.values {
            userContentController.remove(list)
        }
    }

    public func applyAllEnabledExtensions(to controller: WKUserContentController) {
        controller.removeAllScriptMessageHandlers()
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
                injectWebExtension(ext, into: controller, world: world, bridgeTemplate: bridgeTemplate, styleInjectorTemplate: styleInjectorTemplate)
            case .userScript:
                injectUserScript(ext, into: controller, world: world, bridgeTemplate: bridgeTemplate)
            case .userStyle:
                injectUserStyle(ext, into: controller, world: world, styleInjectorTemplate: styleInjectorTemplate)
            }
        }
    }

    // MARK: - Per-Kind Injection

    private func injectWebExtension(
        _ ext: InstalledExtension,
        into controller: WKUserContentController,
        world: WKContentWorld,
        bridgeTemplate: String?,
        styleInjectorTemplate: String?
    ) {
        guard let manifest = ext.manifest,
              let contentScripts = manifest.contentScripts,
              !contentScripts.isEmpty
        else {
            return
        }

        let rootURL = URL(fileURLWithPath: ext.rootDirectoryPath, isDirectory: true)
        if let bridgeTemplate {
            let wrappedBridge = "window.__PRISM_EXTENSION_ID__ = \(Self.jsStringLiteral(ext.id));\n\(bridgeTemplate)"
            controller.addUserScript(
                WKUserScript(source: wrappedBridge, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
            )
        }

        for cs in contentScripts {
            let injectionTime: WKUserScriptInjectionTime = (cs.resolvedRunAt == .documentStart) ? .atDocumentStart : .atDocumentEnd
            let mainFrameOnly = !(cs.allFrames ?? false)

            if let cssFiles = cs.css, !cssFiles.isEmpty, let styleInjectorTemplate {
                var combinedCSS = ""
                for cssPath in cssFiles {
                    let clean = cssPath.hasPrefix("/") ? String(cssPath.dropFirst()) : cssPath
                    if let css = try? String(contentsOf: rootURL.appendingPathComponent(clean), encoding: .utf8) {
                        combinedCSS += css + "\n"
                    }
                }
                if !combinedCSS.isEmpty {
                    let guarded = Self.wrapWithURLMatcher(
                        code: "\(styleInjectorTemplate)\nwindow.__prismInjectUserStyle(\(Self.jsStringLiteral(ext.id)), \(Self.jsStringLiteral(combinedCSS)));",
                        matches: cs.matches,
                        excludeMatches: cs.excludeMatches ?? []
                    )
                    controller.addUserScript(
                        WKUserScript(source: guarded, injectionTime: .atDocumentStart, forMainFrameOnly: mainFrameOnly, in: world)
                    )
                }
            }

            if let jsFiles = cs.js, !jsFiles.isEmpty {
                var combinedJS = ""
                for jsPath in jsFiles {
                    let clean = jsPath.hasPrefix("/") ? String(jsPath.dropFirst()) : jsPath
                    if let js = try? String(contentsOf: rootURL.appendingPathComponent(clean), encoding: .utf8) {
                        combinedJS += js + "\n"
                    }
                }
                if !combinedJS.isEmpty {
                    let guarded = Self.wrapWithURLMatcher(
                        code: combinedJS,
                        matches: cs.matches,
                        excludeMatches: cs.excludeMatches ?? []
                    )
                    controller.addUserScript(
                        WKUserScript(source: guarded, injectionTime: injectionTime, forMainFrameOnly: mainFrameOnly, in: world)
                    )
                }
            }
        }
    }

    private func injectUserScript(
        _ ext: InstalledExtension,
        into controller: WKUserContentController,
        world: WKContentWorld,
        bridgeTemplate: String?
    ) {
        guard let meta = ext.userScript else { return }
        let rootURL = URL(fileURLWithPath: ext.rootDirectoryPath, isDirectory: true)
        guard let scriptSource = try? String(contentsOf: rootURL.appendingPathComponent(meta.scriptFileName), encoding: .utf8) else {
            return
        }

        if let bridgeTemplate {
            let wrappedBridge = "window.__PRISM_EXTENSION_ID__ = \(Self.jsStringLiteral(ext.id));\n\(bridgeTemplate)"
            controller.addUserScript(
                WKUserScript(source: wrappedBridge, injectionTime: .atDocumentStart, forMainFrameOnly: meta.noFrames, in: world)
            )
        }

        var fullSource = ""
        for req in meta.requires {
            if let local = req.localFileName,
               let reqCode = try? String(contentsOf: rootURL.appendingPathComponent(local), encoding: .utf8) {
                fullSource += reqCode + "\n"
            }
        }
        fullSource += scriptSource

        let patterns = meta.matches + meta.includes
        let excludes = meta.excludeMatches + meta.excludes
        let guarded = Self.wrapWithURLMatcher(code: fullSource, matches: patterns, excludeMatches: excludes)
        let injectionTime: WKUserScriptInjectionTime = (meta.runAt == .documentStart) ? .atDocumentStart : .atDocumentEnd

        controller.addUserScript(
            WKUserScript(source: guarded, injectionTime: injectionTime, forMainFrameOnly: meta.noFrames, in: world)
        )
    }

    private func injectUserStyle(
        _ ext: InstalledExtension,
        into controller: WKUserContentController,
        world: WKContentWorld,
        styleInjectorTemplate: String?
    ) {
        guard let meta = ext.userStyle, let styleInjectorTemplate else { return }
        for (idx, section) in meta.sections.enumerated() {
            let conditionJS = Self.userStyleConditionJS(section: section)
            let code = """
            \(styleInjectorTemplate)
            if (\(conditionJS)) {
                window.__prismInjectUserStyle(\(Self.jsStringLiteral("\(ext.id)_\(idx)")), \(Self.jsStringLiteral(section.css)));
            }
            """
            controller.addUserScript(
                WKUserScript(source: code, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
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

    private func reapplyToAllControllers() {
        attachedControllers = attachedControllers.filter { $0.value.controller != nil }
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

    private static func jsStringLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let json = String(data: data, encoding: .utf8),
              json.count >= 2
        else {
            return "\"\""
        }
        return String(json.dropFirst().dropLast())
    }

    private static func wrapWithURLMatcher(code: String, matches: [String], excludeMatches: [String]) -> String {
        let matchesJSON = (try? String(data: JSONEncoder().encode(matches), encoding: .utf8)) ?? "[]"
        let excludesJSON = (try? String(data: JSONEncoder().encode(excludeMatches), encoding: .utf8)) ?? "[]"
        return """
        (function() {
            const __matches = \(matchesJSON);
            const __excludes = \(excludesJSON);
            const __href = String(window.location && window.location.href || "");
            function __globMatch(pattern, url) {
                if (pattern === "<all_urls>" || pattern === "*") return true;
                if (pattern.startsWith("/") && pattern.endsWith("/") && pattern.length >= 2) {
                    try { return new RegExp(pattern.slice(1, -1), "i").test(url); } catch (_) { return false; }
                }
                const escaped = pattern.replace(/[.+?^${}()|[\\]\\\\]/g, "\\\\$&").replace(/\\*/g, ".*");
                try { return new RegExp("^" + escaped + "$", "i").test(url); } catch (_) { return false; }
            }
            if (__excludes.some(p => __globMatch(p, __href))) return;
            if (__matches.length > 0 && !__matches.some(p => __globMatch(p, __href))) return;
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
