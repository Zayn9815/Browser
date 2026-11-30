import Foundation
import PrismCore

public enum RemoteExtensionInstallError: LocalizedError, Sendable {
    case invalidURL
    case unsupportedScheme
    case downloadFailed(Int)
    case emptyPayload

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Enter a valid GitHub, Gist, GreasyFork, or raw .user.js URL."
        case .unsupportedScheme:
            return "Only HTTPS URLs are supported for remote extension installation."
        case .downloadFailed(let status):
            return "Remote download failed with HTTP status \(status)."
        case .emptyPayload:
            return "Downloaded script was empty."
        }
    }
}

public struct ParsedUserscriptMetadata: Sendable, Equatable {
    public let name: String
    public let version: String
    public let description: String
    public let matches: [String]
    public let runAt: String

    public init(
        name: String,
        version: String,
        description: String,
        matches: [String],
        runAt: String
    ) {
        self.name = name
        self.version = version
        self.description = description
        self.matches = matches
        self.runAt = runAt
    }
}

/// Downloads raw `.user.js` scripts from GitHub / Gist / GreasyFork and scaffolds
/// ready-to-run MV3 extension packages or starter templates in `Documents/Extensions/<id>/`.
public actor RemoteExtensionInstaller {
    public static let shared = RemoteExtensionInstaller()

    private let syncService: UnpackedExtensionSyncService
    private let session: URLSession

    public init(
        syncService: UnpackedExtensionSyncService = .shared,
        session: URLSession = .shared
    ) {
        self.syncService = syncService
        self.session = session
    }

    /// Normalizes GitHub blob URLs, Gist URLs, and GreasyFork script URLs to raw `.user.js` endpoints.
    public nonisolated static func normalizeRawUserscriptURL(_ input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "https",
              let host = components.host?.lowercased() else {
            return nil
        }

        // github.com/<owner>/<repo>/blob/<branch>/<path> -> raw.githubusercontent.com/<owner>/<repo>/<branch>/<path>
        if host == "github.com" {
            let parts = components.path.split(separator: "/").map(String.init)
            if parts.count >= 5 && parts[2] == "blob" {
                components.host = "raw.githubusercontent.com"
                var rawParts = [parts[0], parts[1]]
                rawParts.append(contentsOf: parts.dropFirst(3))
                components.path = "/" + rawParts.joined(separator: "/")
                return components.url
            }
        }

        // gist.github.com/<user>/<id> -> gist.githubusercontent.com/<user>/<id>/raw
        if host == "gist.github.com" && !components.path.hasSuffix("/raw") {
            components.host = "gist.githubusercontent.com"
            components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            components.path = "/" + components.path + "/raw"
            return components.url
        }

        return components.url
    }

    public nonisolated static func parseUserscriptMetadata(from source: String, fallbackName: String = "Remote Userscript") -> ParsedUserscriptMetadata {
        var name = fallbackName
        var version = "1.0.0"
        var description = "Installed from remote .user.js"
        var matches: [String] = []
        var runAt = "document_end"

        var inHeader = false
        for rawLine in source.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.contains("==UserScript==") {
                inHeader = true
                continue
            }
            if line.contains("==/UserScript==") {
                break
            }
            guard inHeader, line.hasPrefix("//") else { continue }
            let body = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
            guard body.hasPrefix("@") else { continue }

            let parts = body.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard parts.count == 2 else { continue }
            let tag = String(parts[0]).lowercased()
            let value = String(parts[1]).trimmingCharacters(in: .whitespaces)

            switch tag {
            case "@name":
                if !value.isEmpty { name = value }
            case "@version":
                if !value.isEmpty { version = value }
            case "@description":
                if !value.isEmpty { description = value }
            case "@match", "@include":
                if value == "*" || value == "http*://*" || value == "http*://*/*" {
                    matches.append("<all_urls>")
                } else if ManifestValidator.validateMatchPattern(value) == nil {
                    matches.append(value)
                }
            case "@run-at":
                switch value {
                case "document-start": runAt = "document_start"
                case "document-body", "document-end": runAt = "document_end"
                case "document-idle": runAt = "document_idle"
                default: break
                }
            default:
                break
            }
        }

        if matches.isEmpty {
            matches = ["<all_urls>"]
        }

        return ParsedUserscriptMetadata(
            name: name,
            version: version,
            description: description,
            matches: matches,
            runAt: runAt
        )
    }

    public func installFromRemoteURL(_ urlString: String) async throws -> UnpackedExtensionRecord {
        guard let rawURL = Self.normalizeRawUserscriptURL(urlString) else {
            if urlString.lowercased().hasPrefix("http://") {
                throw RemoteExtensionInstallError.unsupportedScheme
            }
            throw RemoteExtensionInstallError.invalidURL
        }

        var request = URLRequest(url: rawURL)
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw RemoteExtensionInstallError.downloadFailed(http.statusCode)
        }
        guard let scriptSource = String(data: data, encoding: .utf8),
              !scriptSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RemoteExtensionInstallError.emptyPayload
        }

        let fallbackName = rawURL.deletingPathExtension().lastPathComponent
        let meta = Self.parseUserscriptMetadata(from: scriptSource, fallbackName: fallbackName.isEmpty ? "Remote Userscript" : fallbackName)
        let extensionID = "remote-\(UUID().uuidString.prefix(8).lowercased())"

        let manifest = UnpackedExtensionManifest(
            manifestVersion: 3,
            name: meta.name,
            version: meta.version,
            description: meta.description,
            contentScripts: [
                ExtensionContentScriptManifest(
                    matches: meta.matches,
                    js: ["content.user.js"],
                    runAt: meta.runAt
                )
            ]
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(manifest)
        let manifestJSON = String(data: manifestData, encoding: .utf8) ?? "{}"

        try await syncService.writeFile(manifestJSON, relativePath: "manifest.json", extensionID: extensionID)
        try await syncService.writeFile(scriptSource, relativePath: "content.user.js", extensionID: extensionID)

        PrismLogCenter.record(.info, category: .extensions, "Installed remote userscript '\(meta.name)' (\(extensionID))")

        return UnpackedExtensionRecord(
            id: extensionID,
            name: meta.name,
            version: meta.version,
            description: meta.description,
            isEnabled: true,
            source: .remoteUserscript,
            sourceURLString: rawURL.absoluteString,
            lastSyncedAt: Date(),
            lastReloadedAt: Date()
        )
    }

    public func createFromTemplate(
        _ template: ExtensionTemplateKind,
        customName: String? = nil
    ) async throws -> UnpackedExtensionRecord {
        let extensionID = "tpl-\(template.rawValue.lowercased())-\(UUID().uuidString.prefix(6).lowercased())"
        let name = (customName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? template.title

        let (manifestJSON, scriptJS, extraFiles) = Self.templateFiles(for: template, name: name)
        try await syncService.writeFile(manifestJSON, relativePath: "manifest.json", extensionID: extensionID)
        try await syncService.writeFile(scriptJS, relativePath: "content.js", extensionID: extensionID)
        for (path, body) in extraFiles {
            try await syncService.writeFile(body, relativePath: path, extensionID: extensionID)
        }

        PrismLogCenter.record(.info, category: .extensions, "Created extension from template \(template.rawValue) (\(extensionID))")

        return UnpackedExtensionRecord(
            id: extensionID,
            name: name,
            version: "1.0.0",
            description: template.subtitle,
            isEnabled: true,
            source: .starterTemplate,
            lastSyncedAt: Date(),
            lastReloadedAt: Date()
        )
    }

    private nonisolated static func templateFiles(
        for template: ExtensionTemplateKind,
        name: String
    ) -> (manifest: String, script: String, extra: [String: String]) {
        let escapedName = name.replacingOccurrences(of: "\"", with: "\\\"")
        switch template {
        case .darkModeTweaker:
            let manifest = """
            {
              "manifest_version": 3,
              "name": "\(escapedName)",
              "version": "1.0.0",
              "description": "Custom CSS & dark theme tweaker with live hot-reload cleanup.",
              "content_scripts": [
                {
                  "matches": ["<all_urls>"],
                  "js": ["content.js"],
                  "css": ["styles.css"],
                  "run_at": "document_start"
                }
              ]
            }
            """
            let js = """
            (() => {
              const STYLE_ID = '__prism_custom_tweaker';
              function apply() {
                if (document.getElementById(STYLE_ID)) return;
                const s = document.createElement('style');
                s.id = STYLE_ID;
                s.textContent = 'html { scroll-behavior: smooth; }';
                (document.head || document.documentElement).appendChild(s);
              }
              apply();
              window.__prismExtCleanup = () => {
                document.getElementById(STYLE_ID)?.remove();
              };
            })();
            """
            let css = """
            /* Live-reloaded custom stylesheet */
            ::selection {
              background: rgba(217, 22, 63, 0.35);
            }
            """
            return (manifest, js, ["styles.css": css])

        case .elementHider:
            let manifest = """
            {
              "manifest_version": 3,
              "name": "\(escapedName)",
              "version": "1.0.0",
              "description": "Hides cookie banners and distractions via MutationObserver.",
              "content_scripts": [
                {
                  "matches": ["<all_urls>"],
                  "js": ["content.js"],
                  "run_at": "document_end"
                }
              ]
            }
            """
            let js = """
            (() => {
              const SELECTORS = ['[id*="cookie-banner"]', '[class*="newsletter-popup"]'];
              function sweep() {
                for (const sel of SELECTORS) {
                  document.querySelectorAll(sel).forEach((el) => {
                    el.style.setProperty('display', 'none', 'important');
                  });
                }
              }
              sweep();
              const observer = new MutationObserver(sweep);
              observer.observe(document.documentElement, { childList: true, subtree: true });
              window.__prismExtCleanup = () => observer.disconnect();
            })();
            """
            return (manifest, js, [:])

        case .pageEnhancer:
            let manifest = """
            {
              "manifest_version": 3,
              "name": "\(escapedName)",
              "version": "1.0.0",
              "description": "Adds floating scroll-to-top helper and page enhancements.",
              "content_scripts": [
                {
                  "matches": ["https://*/*"],
                  "js": ["content.js"],
                  "run_at": "document_end"
                }
              ]
            }
            """
            let js = """
            (() => {
              const BTN_ID = '__prism_scroll_top_btn';
              if (document.getElementById(BTN_ID)) return;
              const btn = document.createElement('button');
              btn.id = BTN_ID;
              btn.textContent = '↑ Top';
              btn.style.cssText = 'position:fixed;right:14px;bottom:92px;z-index:2147483640;padding:8px 12px;border-radius:999px;border:1px solid rgba(255,255,255,0.25);background:rgba(20,20,28,0.82);color:#fff;font:600 12px -apple-system,sans-serif;backdrop-filter:blur(10px);';
              btn.addEventListener('click', () => window.scrollTo({ top: 0, behavior: 'smooth' }));
              document.body?.appendChild(btn);
              console.info('Page Enhancer active on', location.hostname);
              window.__prismExtCleanup = () => document.getElementById(BTN_ID)?.remove();
            })();
            """
            return (manifest, js, [:])

        case .fetchLogger:
            let manifest = """
            {
              "manifest_version": 3,
              "name": "\(escapedName)",
              "version": "1.0.0",
              "description": "Logs JSON fetch() calls to the extension console.",
              "content_scripts": [
                {
                  "matches": ["<all_urls>"],
                  "js": ["content.js"],
                  "run_at": "document_start"
                }
              ]
            }
            """
            let js = """
            (() => {
              const origFetch = window.fetch;
              if (typeof origFetch !== 'function') return;
              window.fetch = async function (...args) {
                const res = await origFetch.apply(this, args);
                const ct = res.headers?.get('content-type') || '';
                if (ct.includes('application/json')) {
                  console.log('[JSON Fetch]', res.status, res.url);
                }
                return res;
              };
              window.__prismExtCleanup = () => {
                window.fetch = origFetch;
              };
            })();
            """
            return (manifest, js, [:])
        }
    }
}
