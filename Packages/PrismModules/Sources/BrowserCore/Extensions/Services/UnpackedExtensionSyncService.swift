import Foundation
import PrismCore

public enum UnpackedSyncError: LocalizedError, Sendable {
    case missingBookmark
    case bookmarkResolutionFailed(String)
    case securityScopeDenied
    case invalidSourceDirectory

    public var errorDescription: String? {
        switch self {
        case .missingBookmark:
            return "No folder bookmark is stored for this unpacked extension."
        case .bookmarkResolutionFailed(let reason):
            return "Could not resolve folder bookmark: \(reason)"
        case .securityScopeDenied:
            return "iOS denied security-scoped access to the selected folder."
        case .invalidSourceDirectory:
            return "The selected folder does not exist or is not a directory."
        }
    }
}

/// Manages iOS `.minimalBookmark` persistence and diff-based mirroring of unpacked
/// extension folders into `Documents/Extensions/<id>/`.
public actor UnpackedExtensionSyncService {
    public static let shared = UnpackedExtensionSyncService()

    private let customExtensionsRoot: URL?

    public init(customExtensionsRoot: URL? = nil) {
        self.customExtensionsRoot = customExtensionsRoot
    }

    public nonisolated var extensionsRootDirectory: URL {
        if let customExtensionsRoot {
            return customExtensionsRoot
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent("Extensions", isDirectory: true)
    }

    public nonisolated func mirrorDirectory(for extensionID: String) -> URL {
        extensionsRootDirectory.appendingPathComponent(extensionID, isDirectory: true)
    }

    /// Creates an iOS-compatible `.minimalBookmark` for a user-selected unpacked folder.
    public func createBookmark(for folderURL: URL) throws -> Data {
        let didStart = folderURL.startAccessingSecurityScopedResource()
        defer {
            if didStart {
                folderURL.stopAccessingSecurityScopedResource()
            }
        }
        return try folderURL.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    public func syncFromBookmark(
        extensionID: String,
        bookmarkData: Data
    ) throws -> ExtensionSyncDiffReport {
        var isStale = false
        let resolvedURL: URL
        do {
            resolvedURL = try URL(
                resolvingBookmarkData: bookmarkData,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        } catch {
            throw UnpackedSyncError.bookmarkResolutionFailed(error.localizedDescription)
        }

        let didStart = resolvedURL.startAccessingSecurityScopedResource()
        defer {
            if didStart {
                resolvedURL.stopAccessingSecurityScopedResource()
            }
        }

        var refreshedBookmark: Data?
        if isStale {
            refreshedBookmark = try? resolvedURL.bookmarkData(
                options: .minimalBookmark,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }

        return try syncDirectory(
            sourceDirectory: resolvedURL,
            extensionID: extensionID,
            isBookmarkStale: isStale,
            refreshedBookmarkData: refreshedBookmark
        )
    }

    public func syncDirectory(
        sourceDirectory: URL,
        extensionID: String,
        isBookmarkStale: Bool = false,
        refreshedBookmarkData: Data? = nil
    ) throws -> ExtensionSyncDiffReport {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sourceDirectory.path, isDirectory: &isDir), isDir.boolValue else {
            throw UnpackedSyncError.invalidSourceDirectory
        }

        let targetRoot = mirrorDirectory(for: extensionID)
        try fm.createDirectory(at: targetRoot, withIntermediateDirectories: true)

        let sourceFiles = enumerateRelativeFiles(under: sourceDirectory)
        let targetFiles = enumerateRelativeFiles(under: targetRoot)

        var added: [String] = []
        var modified: [String] = []
        var removed: [String] = []
        var unchanged = 0

        for (relPath, srcMeta) in sourceFiles {
            let srcURL = sourceDirectory.appendingPathComponent(relPath)
            let dstURL = targetRoot.appendingPathComponent(relPath)

            if let dstMeta = targetFiles[relPath] {
                let sameSize = srcMeta.size == dstMeta.size
                let sameDate = abs(srcMeta.modifiedAt.timeIntervalSince(dstMeta.modifiedAt)) < 0.5
                if sameSize && sameDate {
                    unchanged += 1
                    continue
                }
                if let srcData = try? Data(contentsOf: srcURL),
                   let dstData = try? Data(contentsOf: dstURL),
                   srcData == dstData {
                    unchanged += 1
                    continue
                }
                try fm.createDirectory(at: dstURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: dstURL.path) {
                    try fm.removeItem(at: dstURL)
                }
                try fm.copyItem(at: srcURL, to: dstURL)
                modified.append(relPath)
            } else {
                try fm.createDirectory(at: dstURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: srcURL, to: dstURL)
                added.append(relPath)
            }
        }

        for relPath in targetFiles.keys where sourceFiles[relPath] == nil {
            let dstURL = targetRoot.appendingPathComponent(relPath)
            try? fm.removeItem(at: dstURL)
            removed.append(relPath)
        }

        PrismLogCenter.record(
            .info,
            category: .extensions,
            "Synced unpacked extension \(extensionID): +\(added.count) ~\(modified.count) -\(removed.count)"
        )

        return ExtensionSyncDiffReport(
            extensionID: extensionID,
            addedFiles: added.sorted(),
            modifiedFiles: modified.sorted(),
            removedFiles: removed.sorted(),
            unchangedCount: unchanged,
            isBookmarkStale: isBookmarkStale,
            refreshedBookmarkData: refreshedBookmarkData,
            syncedAt: Date()
        )
    }

    public func listEditableFiles(for extensionID: String) -> [String] {
        let root = mirrorDirectory(for: extensionID)
        let allowedExtensions: Set<String> = ["json", "js", "mjs", "css", "html", "htm", "txt", "md"]
        return enumerateRelativeFiles(under: root).keys
            .filter { path in
                let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
                return allowedExtensions.contains(ext)
            }
            .sorted { lhs, rhs in
                if lhs == "manifest.json" { return true }
                if rhs == "manifest.json" { return false }
                return lhs < rhs
            }
    }

    public func readFile(relativePath: String, extensionID: String) throws -> String {
        let url = mirrorDirectory(for: extensionID).appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    public func writeFile(_ content: String, relativePath: String, extensionID: String) throws {
        let url = mirrorDirectory(for: extensionID).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    public func deleteMirror(for extensionID: String) {
        let root = mirrorDirectory(for: extensionID)
        try? FileManager.default.removeItem(at: root)
    }

    private struct FileMeta {
        let size: Int64
        let modifiedAt: Date
    }

    private func enumerateRelativeFiles(under root: URL) -> [String: FileMeta] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return [:]
        }

        var result: [String: FileMeta] = [:]
        let rootPath = root.standardizedFileURL.path
        while let item = enumerator.nextObject() as? URL {
            let standardized = item.standardizedFileURL
            guard let values = try? standardized.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  values.isRegularFile == true else {
                continue
            }
            let fullPath = standardized.path
            guard fullPath.hasPrefix(rootPath) else { continue }
            var rel = String(fullPath.dropFirst(rootPath.count))
            if rel.hasPrefix("/") { rel.removeFirst() }
            guard !rel.isEmpty else { continue }
            result[rel] = FileMeta(
                size: Int64(values.fileSize ?? 0),
                modifiedAt: values.contentModificationDate ?? .distantPast
            )
        }
        return result
    }
}
