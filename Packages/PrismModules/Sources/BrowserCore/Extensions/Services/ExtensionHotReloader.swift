import Foundation
import PrismCore
import WebKit

/// Orchestrates the 6-stage hot reload pipeline for unpacked extensions:
/// 1. Sync (from `.minimalBookmark` if present)
/// 2. Validate (`ManifestValidator`)
/// 3. Compile DNR (`declarative_net_request.rule_resources` -> `WKContentRuleListStore`)
/// 4. Cleanup (`window.__prismExtCleanup?.()` in `prism.ext.<id>`)
/// 5. Rebuild (`WKUserScript`s + console shim)
/// 6. Live re-inject into matching `WKWebView`s
@MainActor
public final class ExtensionHotReloader {
    public static let shared = ExtensionHotReloader()

    private let syncService: UnpackedExtensionSyncService
    private let validator: ManifestValidator

    public init(
        syncService: UnpackedExtensionSyncService = .shared,
        validator: ManifestValidator = .shared
    ) {
        self.syncService = syncService
        self.validator = validator
    }

    public static func contentWorld(for extensionID: String) -> WKContentWorld {
        .world(name: "prism.ext.\(extensionID)")
    }

    public func hotReload(
        extensionRecord: inout UnpackedExtensionRecord,
        liveWebViews: [WKWebView]
    ) async -> ExtensionHotReloadResult {
        let startTime = Date()
        let extensionID = extensionRecord.id

        // Stage 1: Sync from bookmark if available
        var syncDiff: ExtensionSyncDiffReport?
        if let bookmarkData = extensionRecord.bookmarkData {
            do {
                let diff = try await syncService.syncFromBookmark(
                    extensionID: extensionID,
                    bookmarkData: bookmarkData
                )
                syncDiff = diff
                if let refreshed = diff.refreshedBookmarkData {
                    extensionRecord.bookmarkData = refreshed
                }
                extensionRecord.lastSyncedAt = diff.syncedAt
            } catch {
                PrismLogCenter.record(
                    .warning,
                    category: .extensions,
                    "Sync skipped for \(extensionID): \(error.localizedDescription)"
                )
            }
        }

        // Stage 2: Validate manifest.json
        let mirrorDir = syncService.mirrorDirectory(for: extensionID)
        let manifestURL = mirrorDir.appendingPathComponent("manifest.json")
        let report = await validator.validate(manifestURL: manifestURL)
        extensionRecord.lastErrorCount = report.errorCount
        extensionRecord.lastWarningCount = report.warningCount

        guard report.isValid, let manifest = report.parsedManifest else {
            let durationMs = Int(Date().timeIntervalSince(startTime) * 1000)
            let message = report.issues.first(where: { $0.severity == .error })?.message ?? "Manifest validation failed."
            PrismLogCenter.record(.error, category: .extensions, "Hot reload aborted for \(extensionID): \(message)")
            return ExtensionHotReloadResult(
                extensionID: extensionID,
                syncDiff: syncDiff,
                validationReport: report,
                dnrRuleCount: 0,
                reinjectedTabCount: 0,
                durationMs: durationMs,
                succeeded: false,
                errorMessage: message
            )
        }

        extensionRecord.name = manifest.name
        extensionRecord.version = manifest.version
        if let desc = manifest.description {
            extensionRecord.description = desc
        }

        // Stage 3: Compile DNR rules if present
        let dnrResult = await compileDNRRuleLists(manifest: manifest, extensionID: extensionID, mirrorDir: mirrorDir)
        extensionRecord.dnrRuleCount = dnrResult.ruleCount

        let world = Self.contentWorld(for: extensionID)

        // Stage 4: Run __prismExtCleanup() in active WebViews
        for webView in liveWebViews {
            _ = try? await webView.evaluateJavaScript(
                "if (typeof window.__prismExtCleanup === 'function') { try { window.__prismExtCleanup(); } catch (_) {} }",
                in: nil,
                contentWorld: world
            )
        }

        // Stage 5: Rebuild WKUserScripts (console shim + content scripts)
        let rebuiltScripts = buildUserScripts(
            manifest: manifest,
            extensionID: extensionID,
            mirrorDir: mirrorDir,
            world: world
        )

        // Stage 6: Live re-inject into matching WebViews
        var reinjectedCount = 0
        if extensionRecord.isEnabled {
            for webView in liveWebViews {
                // Attach compiled DNR rule lists
                let controller = webView.configuration.userContentController
                for ruleList in dnrResult.ruleLists {
                    controller.add(ruleList)
                }

                guard let currentURL = webView.url,
                      matchesAnyContentScript(url: currentURL, manifest: manifest) else {
                    continue
                }

                // Ensure console shim metadata is present before executing scripts
                let shimSource = loadConsoleShimSource(extensionID: extensionID, extensionName: manifest.name)
                if let shimSource {
                    _ = try? await webView.evaluateJavaScript(shimSource, in: nil, contentWorld: world)
                }

                for script in rebuiltScripts {
                    _ = try? await webView.evaluateJavaScript(script.source, in: nil, contentWorld: world)
                }
                reinjectedCount += 1
            }
        }

        extensionRecord.lastReloadedAt = Date()
        let durationMs = Int(Date().timeIntervalSince(startTime) * 1000)

        PrismLogCenter.record(
            .info,
            category: .extensions,
            "Hot reloaded '\(manifest.name)' (\(extensionID)) in \(durationMs) ms across \(reinjectedCount) tab(s), \(dnrResult.ruleCount) DNR rules"
        )

        return ExtensionHotReloadResult(
            extensionID: extensionID,
            syncDiff: syncDiff,
            validationReport: report,
            dnrRuleCount: dnrResult.ruleCount,
            reinjectedTabCount: reinjectedCount,
            durationMs: durationMs,
            succeeded: true,
            errorMessage: nil
        )
    }

    public func buildUserScripts(
        manifest: UnpackedExtensionManifest,
        extensionID: String,
        mirrorDir: URL,
        world: WKContentWorld? = nil
    ) -> [WKUserScript] {
        let targetWorld = world ?? Self.contentWorld(for: extensionID)
        var scripts: [WKUserScript] = []

        if let shimSource = loadConsoleShimSource(extensionID: extensionID, extensionName: manifest.name) {
            scripts.append(WKUserScript(
                source: shimSource,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false,
                in: targetWorld
            ))
        }

        for entry in manifest.contentScripts ?? [] {
            let injectionTime: WKUserScriptInjectionTime = entry.runAt == "document_start" ? .atDocumentStart : .atDocumentEnd
            let mainFrameOnly = !(entry.allFrames ?? false)

            for cssPath in entry.css ?? [] {
                let cssURL = mirrorDir.appendingPathComponent(cssPath)
                if let cssContent = try? String(contentsOf: cssURL, encoding: .utf8) {
                    let wrappedCSS = Self.wrapCSSInjection(cssContent, identifier: "\(extensionID)-\(cssPath)")
                    scripts.append(WKUserScript(
                        source: wrappedCSS,
                        injectionTime: .atDocumentStart,
                        forMainFrameOnly: mainFrameOnly,
                        in: targetWorld
                    ))
                }
            }

            for jsPath in entry.js ?? [] {
                let jsURL = mirrorDir.appendingPathComponent(jsPath)
                if let jsContent = try? String(contentsOf: jsURL, encoding: .utf8) {
                    scripts.append(WKUserScript(
                        source: jsContent,
                        injectionTime: injectionTime,
                        forMainFrameOnly: mainFrameOnly,
                        in: targetWorld
                    ))
                }
            }
        }

        return scripts
    }

    private func loadConsoleShimSource(extensionID: String, extensionName: String) -> String? {
        guard let url = Bundle.module.url(forResource: "ExtensionConsoleShim.user", withExtension: "js"),
              let shimBody = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        let escapedID = extensionID.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let escapedName = extensionName.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return """
        window.__prismExtId = "\(escapedID)";
        window.__prismExtName = "\(escapedName)";
        \(shimBody)
        """
    }

    private func compileDNRRuleLists(
        manifest: UnpackedExtensionManifest,
        extensionID: String,
        mirrorDir: URL
    ) async -> (ruleLists: [WKContentRuleList], ruleCount: Int) {
        guard let resources = manifest.declarativeNetRequest?.ruleResources,
              !resources.isEmpty,
              let store = WKContentRuleListStore.default() else {
            return ([], 0)
        }

        var compiled: [WKContentRuleList] = []
        var totalRules = 0

        for resource in resources where resource.enabled {
            let fileURL = mirrorDir.appendingPathComponent(resource.path)
            guard let data = try? Data(contentsOf: fileURL),
                  let rawJSON = String(data: data, encoding: .utf8) else {
                continue
            }

            let identifier = "prism.ext.dnr.\(extensionID).\(resource.id)"
            let converted = Self.convertMV3DNRToWebKitJSONIfNeeded(data: data, fallbackRaw: rawJSON)
            totalRules += converted.ruleCount

            if let list = try? await store.compileContentRuleList(
                forIdentifier: identifier,
                encodedContentRuleList: converted.jsonString
            ) {
                compiled.append(list)
            }
        }

        return (compiled, totalRules)
    }

    private static func convertMV3DNRToWebKitJSONIfNeeded(
        data: Data,
        fallbackRaw: String
    ) -> (jsonString: String, ruleCount: Int) {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return (fallbackRaw, 0)
        }
        // If already in WebKit ContentBlocker format (`trigger` + `action.type`), pass through
        if let first = array.first, first["trigger"] != nil {
            return (fallbackRaw, array.count)
        }

        var webkitRules: [[String: Any]] = []
        for rule in array {
            guard let condition = rule["condition"] as? [String: Any],
                  let action = rule["action"] as? [String: Any],
                  let actionType = action["type"] as? String else {
                continue
            }
            let urlFilter = (condition["regexFilter"] as? String)
                ?? (condition["urlFilter"] as? String)
                ?? ".*"

            let mappedType: String
            switch actionType {
            case "block": mappedType = "block"
            case "allow", "allowAllRequests": mappedType = "ignore-previous-rules"
            case "upgradeScheme": mappedType = "make-https"
            default: continue
            }

            webkitRules.append([
                "trigger": ["url-filter": urlFilter],
                "action": ["type": mappedType],
            ])
        }

        guard let encoded = try? JSONSerialization.data(withJSONObject: webkitRules),
              let str = String(data: encoded, encoding: .utf8) else {
            return ("[]", 0)
        }
        return (str, webkitRules.count)
    }

    private static func wrapCSSInjection(_ css: String, identifier: String) -> String {
        let escapedID = identifier.replacingOccurrences(of: "'", with: "\\'")
        let escapedCSS = css
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "${", with: "\\${")
        return """
        (() => {
          const id = '__prism_ext_css_\(escapedID)';
          document.getElementById(id)?.remove();
          const style = document.createElement('style');
          style.id = id;
          style.textContent = `\(escapedCSS)`;
          (document.head || document.documentElement)?.appendChild(style);
        })();
        """
    }

    private func matchesAnyContentScript(url: URL, manifest: UnpackedExtensionManifest) -> Bool {
        guard let scripts = manifest.contentScripts, !scripts.isEmpty else { return false }
        let urlString = url.absoluteString
        for script in scripts {
            for pattern in script.matches {
                if Self.urlMatchesPattern(urlString, pattern: pattern) {
                    return true
                }
            }
        }
        return false
    }

    private static func urlMatchesPattern(_ urlString: String, pattern: String) -> Bool {
        if pattern == "<all_urls>" { return true }
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              let schemeRange = pattern.range(of: "://") else {
            return false
        }
        let pScheme = String(pattern[..<schemeRange.lowerBound]).lowercased()
        if pScheme != "*" && pScheme != scheme { return false }

        let rest = String(pattern[schemeRange.upperBound...])
        guard let slashIdx = rest.firstIndex(of: "/") else { return false }
        let pHost = String(rest[..<slashIdx]).lowercased()
        if pHost == "*" { return true }
        if pHost.hasPrefix("*.") {
            let domain = String(pHost.dropFirst(2))
            return host == domain || host.hasSuffix("." + domain)
        }
        return host == pHost
    }
}
