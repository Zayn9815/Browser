import Foundation
import UIKit
import WebKit

@MainActor
public final class ExtensionMessageBus: ExtensionReplyHandling {
    public static let handlerName = "prismExtBridge"

    private let registryStore: ExtensionRegistryStore
    private let storageStore: ExtensionStorageStore
    private weak var tabHost: (any ExtensionTabHost)?
    private let urlSession: URLSession

    public var onStorageChanged: (@MainActor (_ extensionID: String, _ area: ExtensionStorageArea, _ changes: [String: StorageChange]) -> Void)?
    public var onRuntimeMessage: (@MainActor (_ extensionID: String, _ payload: Any) async -> Any?)?

    public init(
        registryStore: ExtensionRegistryStore,
        storageStore: ExtensionStorageStore,
        tabHost: (any ExtensionTabHost)? = nil,
        urlSession: URLSession = .shared
    ) {
        self.registryStore = registryStore
        self.storageStore = storageStore
        self.tabHost = tabHost
        self.urlSession = urlSession
    }

    public func setTabHost(_ host: (any ExtensionTabHost)?) {
        self.tabHost = host
    }

    public func handleBridgeMessage(_ message: WKScriptMessage) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any],
              let extensionID = (body["extensionId"] as? String) ?? (body["extId"] as? String),
              let action = (body["action"] as? String) ?? (body["method"] as? String),
              !extensionID.isEmpty,
              !action.isEmpty
        else {
            return (nil, ExtensionEngineError.invalidMessagePayload("Missing extensionId or action.").localizedDescription)
        }

        let payload = body["payload"] as? [String: Any] ?? [:]

        do {
            let result = try await dispatch(action: action, extensionID: extensionID, payload: payload)
            return (result ?? NSNull(), nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    private func dispatch(action: String, extensionID: String, payload: [String: Any]) async throws -> Any? {
        switch action {
        // MARK: - chrome.storage
        case "storage.get":
            let area = ExtensionStorageArea(rawValue: (payload["area"] as? String) ?? "local") ?? .local
            let keys = payload["keys"] as? [String]
            var defaults: [String: JSONValue]?
            if let rawDefaults = payload["defaults"] as? [String: Any] {
                var parsed: [String: JSONValue] = [:]
                for (k, v) in rawDefaults {
                    if let jv = JSONValue.from(foundationObject: v) { parsed[k] = jv }
                }
                defaults = parsed
            }
            let values = try await storageStore.get(extensionID: extensionID, area: area, keys: keys, defaults: defaults)
            return values.mapValues(\.foundationObject)

        case "storage.set":
            let area = ExtensionStorageArea(rawValue: (payload["area"] as? String) ?? "local") ?? .local
            let rawItems = payload["items"] as? [String: Any] ?? [:]
            var items: [String: JSONValue] = [:]
            for (k, v) in rawItems {
                if let jv = JSONValue.from(foundationObject: v) {
                    items[k] = jv
                }
            }
            let changes = try await storageStore.set(extensionID: extensionID, area: area, items: items)
            if !changes.isEmpty {
                onStorageChanged?(extensionID, area, changes)
            }
            return true

        case "storage.remove":
            let area = ExtensionStorageArea(rawValue: (payload["area"] as? String) ?? "local") ?? .local
            let keys = payload["keys"] as? [String] ?? []
            let changes = try await storageStore.remove(extensionID: extensionID, area: area, keys: keys)
            if !changes.isEmpty {
                onStorageChanged?(extensionID, area, changes)
            }
            return true

        case "storage.clear":
            let area = ExtensionStorageArea(rawValue: (payload["area"] as? String) ?? "local") ?? .local
            let changes = try await storageStore.clear(extensionID: extensionID, area: area)
            if !changes.isEmpty {
                onStorageChanged?(extensionID, area, changes)
            }
            return true

        case "storage.getBytesInUse":
            let area = ExtensionStorageArea(rawValue: (payload["area"] as? String) ?? "local") ?? .local
            let keys = payload["keys"] as? [String]
            return try await storageStore.getBytesInUse(extensionID: extensionID, area: area, keys: keys)

        // MARK: - chrome.runtime
        case "runtime.getManifest":
            guard let ext = try await registryStore.extension(withID: extensionID) else {
                throw ExtensionEngineError.extensionNotFound(extensionID)
            }
            if let manifest = ext.manifest {
                let data = try JSONEncoder().encode(manifest)
                return try JSONSerialization.jsonObject(with: data)
            }
            return [
                "name": ext.name,
                "version": ext.version,
                "description": ext.description,
                "manifest_version": 3,
            ]

        case "runtime.getURL":
            let path = payload["path"] as? String ?? ""
            let clean = Self.normalizeRelativePath(path)
            return "\(ExtensionSchemeHandler.scheme)://\(extensionID)/\(clean)"

        case "runtime.getPlatformInfo":
            return [
                "os": "ios",
                "arch": "arm64",
                "nacl_arch": "arm",
            ]

        case "runtime.sendMessage":
            if let onRuntimeMessage {
                let msgPayload = payload["message"] ?? NSNull()
                return await onRuntimeMessage(extensionID, msgPayload)
            }
            return NSNull()

        // MARK: - chrome.tabs
        case "tabs.query":
            let active = payload["active"] as? Bool
            let urlPattern = payload["url"] as? String
            let tabs = tabHost?.extensionQueryTabs(activeOnly: active, urlPattern: urlPattern) ?? []
            return tabs.map { $0.toDictionary() }

        case "tabs.getCurrent":
            return tabHost?.extensionActiveTab()?.toDictionary()

        case "tabs.create":
            guard let rawURL = payload["url"] as? String, let url = URL(string: rawURL) else {
                throw ExtensionEngineError.invalidMessagePayload("Invalid tabs.create URL.")
            }
            let active = payload["active"] as? Bool ?? true
            return tabHost?.extensionCreateTab(url: url, active: active)?.toDictionary()

        case "tabs.update":
            let tabID = payload["tabId"] as? Int
            let url = (payload["url"] as? String).flatMap(URL.init(string:))
            let active = payload["active"] as? Bool
            return tabHost?.extensionUpdateTab(tabID: tabID, url: url, active: active)?.toDictionary()

        case "tabs.remove":
            if let tabID = payload["tabId"] as? Int {
                return tabHost?.extensionCloseTab(tabID: tabID) ?? false
            }
            return false

        case "tabs.reload":
            let tabID = payload["tabId"] as? Int
            return tabHost?.extensionReloadTab(tabID: tabID) ?? false

        case "tabs.sendMessage":
            let tabID = payload["tabId"] as? Int
            let msgJSON = Self.serializeJSONFragment(payload["message"] ?? NSNull())
            return try await tabHost?.extensionSendMessageToTab(
                tabID: tabID,
                extensionID: extensionID,
                payloadJSON: msgJSON
            )

        // MARK: - chrome.scripting
        case "scripting.executeScript":
            let tabID = payload["tabId"] as? Int
            var code = payload["code"] as? String ?? ""
            if code.isEmpty, let files = payload["files"] as? [String], !files.isEmpty,
               let ext = try await registryStore.extension(withID: extensionID) {
                code = Self.loadExtensionFiles(files, rootDirectoryPath: ext.rootDirectoryPath)
            }
            let requestedWorld = (payload["world"] as? String)?.uppercased()
            let worldName = (requestedWorld == "MAIN") ? "MAIN" : "prism.ext.\(extensionID)"
            return try await tabHost?.extensionExecuteScript(tabID: tabID, worldName: worldName, code: code)

        case "scripting.insertCSS":
            let tabID = payload["tabId"] as? Int
            var css = payload["css"] as? String ?? ""
            if css.isEmpty, let files = payload["files"] as? [String], !files.isEmpty,
               let ext = try await registryStore.extension(withID: extensionID) {
                css = Self.loadExtensionFiles(files, rootDirectoryPath: ext.rootDirectoryPath)
            }
            try await tabHost?.extensionInsertCSS(tabID: tabID, css: css)
            return true

        case "scripting.removeCSS":
            let tabID = payload["tabId"] as? Int
            var css = payload["css"] as? String ?? ""
            if css.isEmpty, let files = payload["files"] as? [String], !files.isEmpty,
               let ext = try await registryStore.extension(withID: extensionID) {
                css = Self.loadExtensionFiles(files, rootDirectoryPath: ext.rootDirectoryPath)
            }
            try await tabHost?.extensionRemoveCSS(tabID: tabID, css: css)
            return true

        // MARK: - chrome.i18n
        case "i18n.getUILanguage":
            return Locale.preferredLanguages.first ?? "en"

        case "i18n.getMessage":
            let key = payload["messageName"] as? String ?? ""
            guard let ext = try await registryStore.extension(withID: extensionID) else {
                return ""
            }
            return resolveI18nMessage(key: key, extensionRecord: ext)

        // MARK: - GM_* APIs
        case "gm.getValue":
            let key = payload["key"] as? String ?? ""
            let values = try await storageStore.get(extensionID: extensionID, area: .local, keys: [key])
            if let found = values[key] {
                return ["found": true, "value": found.foundationObject]
            }
            return ["found": false]

        case "gm.setValue":
            guard let key = payload["key"] as? String else {
                throw ExtensionEngineError.invalidMessagePayload("gm.setValue requires key")
            }
            let val = payload["value"].flatMap { JSONValue.from(foundationObject: $0) } ?? .null
            _ = try await storageStore.set(extensionID: extensionID, area: .local, items: [key: val])
            return true

        case "gm.deleteValue":
            guard let key = payload["key"] as? String else { return false }
            _ = try await storageStore.remove(extensionID: extensionID, area: .local, keys: [key])
            return true

        case "gm.listValues":
            let all = try await storageStore.get(extensionID: extensionID, area: .local)
            return Array(all.keys).sorted()

        case "gm.getResourceText":
            let name = payload["name"] as? String ?? ""
            guard let ext = try await registryStore.extension(withID: extensionID),
                  let res = ext.userScript?.resources.first(where: { $0.name == name }),
                  let localFile = res.localFileName
            else {
                return ""
            }
            let fileURL = URL(fileURLWithPath: ext.rootDirectoryPath).appendingPathComponent(localFile)
            return (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""

        case "gm.getResourceURL":
            let name = payload["name"] as? String ?? ""
            guard let ext = try await registryStore.extension(withID: extensionID),
                  let res = ext.userScript?.resources.first(where: { $0.name == name }),
                  let localFile = res.localFileName
            else {
                return ""
            }
            return "\(ExtensionSchemeHandler.scheme)://\(extensionID)/\(localFile)"

        case "gm.openInTab":
            guard let rawURL = payload["url"] as? String, let url = URL(string: rawURL) else {
                return false
            }
            let active = payload["active"] as? Bool ?? true
            _ = tabHost?.extensionCreateTab(url: url, active: active)
            return true

        case "gm.setClipboard":
            let text = payload["text"] as? String ?? ""
            UIPasteboard.general.string = text
            return true

        case "gm.xmlHttpRequest":
            return try await performCORSFreeRequest(payload: payload)

        default:
            throw ExtensionEngineError.invalidMessagePayload("Unknown bridge action: \(action)")
        }
    }

    private func performCORSFreeRequest(payload: [String: Any]) async throws -> [String: Any] {
        guard let rawURL = payload["url"] as? String, let url = URL(string: rawURL) else {
            throw ExtensionEngineError.invalidMessagePayload("GM_xmlhttpRequest missing valid url.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = ((payload["method"] as? String) ?? "GET").uppercased()
        if let headers = payload["headers"] as? [String: String] {
            for (k, v) in headers {
                request.setValue(v, forHTTPHeaderField: k)
            }
        }
        if let bodyString = payload["data"] as? String {
            request.httpBody = Data(bodyString.utf8)
        }
        if let timeoutMs = payload["timeout"] as? Double, timeoutMs > 0 {
            request.timeoutInterval = timeoutMs / 1_000.0
        }

        let (data, response) = try await urlSession.data(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 200
        let statusText = HTTPURLResponse.localizedString(forStatusCode: status)
        let responseText = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""

        var rawHeaders = ""
        if let allHeaders = http?.allHeaderFields {
            rawHeaders = allHeaders.map { "\($0.key): \($0.value)" }.joined(separator: "\r\n")
        }

        return [
            "status": status,
            "statusText": statusText,
            "responseHeaders": rawHeaders,
            "responseText": responseText,
            "finalUrl": response.url?.absoluteString ?? rawURL,
        ]
    }

    private func resolveI18nMessage(key: String, extensionRecord: InstalledExtension) -> String {
        let rootURL = URL(fileURLWithPath: extensionRecord.rootDirectoryPath, isDirectory: true)
        let preferred = Locale.current.language.languageCode?.identifier ?? "en"
        let defaultLocale = extensionRecord.manifest?.defaultLocale ?? "en"
        let candidates = [preferred, defaultLocale, "en"]

        for locale in candidates {
            let fileURL = rootURL
                .appendingPathComponent("_locales", isDirectory: true)
                .appendingPathComponent(locale, isDirectory: true)
                .appendingPathComponent("messages.json")
            guard let data = try? Data(contentsOf: fileURL),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let entry = json[key] as? [String: Any],
                  let message = entry["message"] as? String
            else {
                continue
            }
            return message
        }
        return ""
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

    private static func loadExtensionFiles(_ files: [String], rootDirectoryPath: String) -> String {
        let rootURL = URL(fileURLWithPath: rootDirectoryPath, isDirectory: true)
        var combined = ""
        for filePath in files {
            let clean = normalizeRelativePath(filePath)
            guard !clean.isEmpty, !clean.contains("..") else { continue }
            let target = rootURL.appendingPathComponent(clean)
            if let content = try? String(contentsOf: target, encoding: .utf8) {
                combined += content + "\n"
            }
        }
        return combined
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
}
