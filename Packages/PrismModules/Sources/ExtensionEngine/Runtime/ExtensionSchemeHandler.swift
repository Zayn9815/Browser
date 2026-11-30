import Foundation
import UniformTypeIdentifiers
import WebKit

@MainActor
public final class ExtensionSchemeHandler: NSObject, WKURLSchemeHandler {
    public static let scheme = "prism-ext"

    private let registryStore: ExtensionRegistryStore
    private var cancelledTasks: Set<ObjectIdentifier> = []

    public init(registryStore: ExtensionRegistryStore) {
        self.registryStore = registryStore
        super.init()
    }

    public func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        guard let requestURL = urlSchemeTask.request.url,
              requestURL.scheme?.lowercased() == Self.scheme,
              let extensionID = requestURL.host,
              !extensionID.isEmpty
        else {
            failIfActive(urlSchemeTask, taskID: taskID, error: ExtensionEngineError.unsafeArchivePath("Invalid prism-ext URL"))
            return
        }

        let mainDocURL = urlSchemeTask.request.mainDocumentURL
        let refererHeader = urlSchemeTask.request.value(forHTTPHeaderField: "Referer")

        Task { @MainActor [weak self] in
            guard let self else { return }
            guard !self.cancelledTasks.contains(taskID) else {
                self.cancelledTasks.remove(taskID)
                return
            }

            do {
                guard let ext = try await self.registryStore.extension(withID: extensionID) else {
                    self.failIfActive(urlSchemeTask, taskID: taskID, error: ExtensionEngineError.extensionNotFound(extensionID))
                    return
                }

                let rawRelativePath = requestURL.path
                if rawRelativePath.contains("..") || rawRelativePath.contains("\0") || rawRelativePath.contains("\\") {
                    self.failIfActive(urlSchemeTask, taskID: taskID, error: ExtensionEngineError.unsafeArchivePath(rawRelativePath))
                    return
                }
                let cleanRelative = Self.normalizeRelativePath(rawRelativePath)
                let resolvedRelative = cleanRelative.isEmpty ? "index.html" : cleanRelative

                // Enforce web_accessible_resources when loaded from a non-extension origin
                let originURL = mainDocURL ?? refererHeader.flatMap(URL.init(string:))
                var isCrossOriginWebResource = false
                if let originURL, originURL.scheme?.lowercased() != Self.scheme {
                    isCrossOriginWebResource = true
                    if !Self.isWebAccessible(path: resolvedRelative, originURL: originURL, extensionRecord: ext) {
                        self.failIfActive(
                            urlSchemeTask,
                            taskID: taskID,
                            error: ExtensionEngineError.webAccessibleResourceDenied(resolvedRelative)
                        )
                        return
                    }
                }

                let rootURL = URL(fileURLWithPath: ext.rootDirectoryPath, isDirectory: true)
                    .standardizedFileURL
                    .resolvingSymlinksInPath()
                let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
                let fileURL = rootURL.appendingPathComponent(resolvedRelative, isDirectory: false)

                // Reject symlinks on every path component up to fileURL
                if try Self.containsSymlink(from: rootURL, to: fileURL) {
                    self.failIfActive(
                        urlSchemeTask,
                        taskID: taskID,
                        error: ExtensionEngineError.symlinkNotAllowed(resolvedRelative)
                    )
                    return
                }

                let canonicalFile = fileURL.standardizedFileURL.resolvingSymlinksInPath()
                guard canonicalFile.path.hasPrefix(rootPrefix) else {
                    self.failIfActive(
                        urlSchemeTask,
                        taskID: taskID,
                        error: ExtensionEngineError.unsafeArchivePath(resolvedRelative)
                    )
                    return
                }

                guard FileManager.default.fileExists(atPath: canonicalFile.path) else {
                    let notFound = NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist)
                    self.failIfActive(urlSchemeTask, taskID: taskID, error: notFound)
                    return
                }

                let data = try Data(contentsOf: canonicalFile)
                let mimeType = Self.strictMIMEType(for: canonicalFile)
                let csp = ext.manifest?.contentSecurityPolicy?.resolvedExtensionPagesPolicy
                    ?? "script-src 'self'; object-src 'self';"

                var headers: [String: String] = [
                    "Content-Type": mimeType,
                    "Content-Length": "\(data.count)",
                    "X-Content-Type-Options": "nosniff",
                    "Content-Security-Policy": csp,
                    "Cache-Control": "no-store",
                ]
                if isCrossOriginWebResource {
                    headers["Access-Control-Allow-Origin"] = "*"
                }

                guard let response = HTTPURLResponse(
                    url: requestURL,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: headers
                ) else {
                    self.failIfActive(urlSchemeTask, taskID: taskID, error: URLError(.unknown))
                    return
                }

                guard !self.cancelledTasks.contains(taskID) else {
                    self.cancelledTasks.remove(taskID)
                    return
                }
                urlSchemeTask.didReceive(response)
                urlSchemeTask.didReceive(data)
                urlSchemeTask.didFinish()
            } catch {
                self.failIfActive(urlSchemeTask, taskID: taskID, error: error)
            }
        }
    }

    public func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        cancelledTasks.insert(ObjectIdentifier(urlSchemeTask))
    }

    private func failIfActive(_ task: any WKURLSchemeTask, taskID: ObjectIdentifier, error: Error) {
        if cancelledTasks.contains(taskID) {
            cancelledTasks.remove(taskID)
            return
        }
        task.didFailWithError(error)
    }

    private static func normalizeRelativePath(_ rawPath: String) -> String {
        var cleaned = rawPath
        while cleaned.hasPrefix("/") {
            cleaned = String(cleaned.dropFirst())
        }
        while cleaned.hasPrefix("./") {
            cleaned = String(cleaned.dropFirst(2))
        }
        return cleaned
    }

    private static func containsSymlink(from rootURL: URL, to fileURL: URL) throws -> Bool {
        let fm = FileManager.default
        var current = fileURL
        let rootPath = rootURL.standardizedFileURL.path
        while current.standardizedFileURL.path != rootPath && current.path.count > rootPath.count {
            if fm.fileExists(atPath: current.path) {
                let values = try current.resourceValues(forKeys: [.isSymbolicLinkKey])
                if values.isSymbolicLink == true {
                    return true
                }
            }
            current = current.deletingLastPathComponent()
        }
        return false
    }

    private static func isWebAccessible(
        path: String,
        originURL: URL,
        extensionRecord: InstalledExtension
    ) -> Bool {
        if extensionRecord.kind == .userScript,
           let resources = extensionRecord.userScript?.resources {
            if resources.contains(where: { $0.localFileName == path }) {
                return true
            }
        }
        guard let war = extensionRecord.manifest?.webAccessibleResources else {
            return false
        }
        switch war {
        case .mv2(let patterns):
            return patterns.contains { matchesResourceGlob(path: path, pattern: $0) }
        case .mv3(let entries):
            for entry in entries {
                let pathMatches = entry.resources.contains { matchesResourceGlob(path: path, pattern: $0) }
                guard pathMatches else { continue }
                guard let matches = entry.matches, !matches.isEmpty else {
                    return true
                }
                if URLMatchPatternCompiler.matches(url: originURL, matchPatterns: matches) {
                    return true
                }
            }
            return false
        }
    }

    private static func matchesResourceGlob(path: String, pattern: String) -> Bool {
        let normalizedPattern = normalizeRelativePath(pattern)
        if normalizedPattern == "*" || normalizedPattern == "**/*" {
            return true
        }
        let escaped = NSRegularExpression.escapedPattern(for: normalizedPattern)
            .replacingOccurrences(of: "\\*", with: ".*")
        guard let regex = try? NSRegularExpression(pattern: "^\(escaped)$", options: []) else {
            return path == normalizedPattern
        }
        let range = NSRange(location: 0, length: (path as NSString).length)
        return regex.firstMatch(in: path, range: range) != nil
    }

    private static func strictMIMEType(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "js", "mjs":
            return "application/javascript; charset=utf-8"
        case "css":
            return "text/css; charset=utf-8"
        case "html", "htm":
            return "text/html; charset=utf-8"
        case "json":
            return "application/json; charset=utf-8"
        case "svg":
            return "image/svg+xml"
        default:
            if let utType = UTType(filenameExtension: ext),
               let mime = utType.preferredMIMEType {
                return mime
            }
            return "application/octet-stream"
        }
    }
}
