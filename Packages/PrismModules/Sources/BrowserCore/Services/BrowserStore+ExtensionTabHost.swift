import ExtensionEngine
import Foundation
import WebKit

extension BrowserStore {
    private func tabInfo(at index: Int) -> ExtensionTabInfo? {
        guard tabs.indices.contains(index) else { return nil }
        let tab = tabs[index]
        return ExtensionTabInfo(
            id: index + 1,
            windowId: 1,
            index: index,
            url: tab.urlString.isEmpty ? nil : tab.urlString,
            title: tab.title.isEmpty ? nil : tab.title,
            active: tab.id == activeTabID,
            incognito: tab.isIncognito
        )
    }

    private func resolveTab(for tabID: Int?) -> BrowserTabState? {
        if let tabID {
            let idx = tabID - 1
            guard tabs.indices.contains(idx) else { return nil }
            return tabs[idx]
        }
        return activeTab
    }

    public func extensionQueryTabs(activeOnly: Bool?, urlPattern: String?) -> [ExtensionTabInfo] {
        var results: [ExtensionTabInfo] = []
        results.reserveCapacity(tabs.count)
        for index in tabs.indices {
            let tab = tabs[index]
            if let activeOnly, activeOnly != (tab.id == activeTabID) {
                continue
            }
            if let urlPattern, !urlPattern.isEmpty {
                guard let tabURL = tab.currentURL,
                      MatchPatternMatcher.matches(url: tabURL, pattern: urlPattern) else {
                    continue
                }
            }
            if let info = tabInfo(at: index) {
                results.append(info)
            }
        }
        return results
    }

    public func extensionActiveTab() -> ExtensionTabInfo? {
        guard let idx = activeTabIndex else { return nil }
        return tabInfo(at: idx)
    }

    public func extensionCreateTab(url: URL, active: Bool) -> ExtensionTabInfo? {
        let newID = createTab(url: url, isIncognito: false, activate: active)
        guard let idx = tabs.firstIndex(where: { $0.id == newID }) else { return nil }
        return tabInfo(at: idx)
    }

    public func extensionUpdateTab(tabID: Int?, url: URL?, active: Bool?) -> ExtensionTabInfo? {
        guard let target = resolveTab(for: tabID),
              let idx = tabs.firstIndex(where: { $0.id == target.id }) else {
            return nil
        }
        if active == true {
            selectTab(target.id)
        }
        if let url {
            if target.id == activeTabID {
                navigate(to: url)
            } else {
                tabs[idx].urlString = url.absoluteString
                if let webView = webViewPool.existingWebView(for: target.id) {
                    webView.load(URLRequest(url: url))
                }
            }
        }
        return tabInfo(at: idx)
    }

    public func extensionCloseTab(tabID: Int) -> Bool {
        let idx = tabID - 1
        guard tabs.indices.contains(idx) else { return false }
        closeTab(tabs[idx].id)
        return true
    }

    public func extensionReloadTab(tabID: Int?) -> Bool {
        guard let target = resolveTab(for: tabID) else { return false }
        if target.id == activeTabID {
            reloadOrStop()
            return true
        }
        if let webView = webViewPool.existingWebView(for: target.id) {
            webView.reload()
            return true
        }
        return false
    }

    public func extensionExecuteScript(tabID: Int?, worldName: String, code: String) async throws -> Any? {
        guard let target = resolveTab(for: tabID),
              let webView = webViewPool.existingWebView(for: target.id) else {
            return nil
        }
        let world: WKContentWorld = worldName.isEmpty ? .page : .world(name: worldName)
        return try await webView.evaluateJavaScript(code, in: nil, in: world)
    }

    public func extensionInsertCSS(tabID: Int?, css: String) async throws {
        guard let target = resolveTab(for: tabID),
              let webView = webViewPool.existingWebView(for: target.id) else {
            return
        }
        guard let data = try? JSONSerialization.data(withJSONObject: [css]),
              let json = String(data: data, encoding: .utf8),
              json.count >= 2 else {
            return
        }
        let cssLiteral = String(json.dropFirst().dropLast())
        let js = """
        (function() {
            const style = document.createElement('style');
            style.setAttribute('data-prism-ext-css', '1');
            style.textContent = \(cssLiteral);
            (document.head || document.documentElement).appendChild(style);
        })();
        """
        _ = try await webView.evaluateJavaScript(js, in: nil, in: .page)
    }

    public func extensionRemoveCSS(tabID: Int?, css: String) async throws {
        guard let target = resolveTab(for: tabID),
              let webView = webViewPool.existingWebView(for: target.id) else {
            return
        }
        guard let data = try? JSONSerialization.data(withJSONObject: [css]),
              let json = String(data: data, encoding: .utf8),
              json.count >= 2 else {
            return
        }
        let cssLiteral = String(json.dropFirst().dropLast())
        let js = """
        (function() {
            const target = \(cssLiteral);
            document.querySelectorAll('style[data-prism-ext-css="1"]').forEach(el => {
                if (el.textContent === target) el.remove();
            });
        })();
        """
        _ = try await webView.evaluateJavaScript(js, in: nil, in: .page)
    }

    public func extensionSendMessageToTab(tabID: Int?, extensionID: String, payloadJSON: String) async throws -> Any? {
        guard let target = resolveTab(for: tabID),
              let webView = webViewPool.existingWebView(for: target.id) else {
            return nil
        }
        let world = ExtensionRuntimeCoordinator.contentWorld(for: extensionID)
        let js = """
        (function() {
            if (window.__prismDispatchTabMessage) {
                return window.__prismDispatchTabMessage(\(payloadJSON));
            }
            return null;
        })();
        """
        return try await webView.evaluateJavaScript(js, in: nil, in: world)
    }
}
