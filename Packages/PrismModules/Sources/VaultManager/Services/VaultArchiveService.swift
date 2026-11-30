import Foundation
import ZIPFoundation

public enum VaultArchiveError: LocalizedError, Sendable {
    case invalidArchive(String)
    case unsafeArchiveEntry(String)
    case archiveLimitExceeded(String)
    case emptySelection
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidArchive(let detail):
            return "Invalid archive: \(detail)"
        case .unsafeArchiveEntry(let path):
            return "Blocked unsafe archive entry: \(path)"
        case .archiveLimitExceeded(let detail):
            return "Archive exceeds safety limits: \(detail)"
        case .emptySelection:
            return "Select at least one file or folder to compress."
        case .cancelled:
            return "Archive operation was cancelled."
        }
    }
}

public actor VaultArchiveService {
    public static let maxEntryCount = 10_000
    public static let maxTotalUncompressedBytes: UInt64 = 2 * 1024 * 1024 * 1024 // 2 GiB

    public init() {}

    /// Extracts a ZIP archive into `destinationFolder` via an atomic sibling staging directory,
    /// enforcing strict path-traversal rejection, symlink rejection, 10,000-entry & 2 GiB caps,
    /// and streaming decompression. Yields progress values in `0.0...1.0`.
    public func extractArchive(
        at sourceURL: URL,
        destinationFolder: URL
    ) throws -> AsyncThrowingStream<Double, Error> {
        let fm = FileManager.default
        let parentDir = destinationFolder.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let archive: Archive
        do {
            archive = try Archive(url: sourceURL, accessMode: .read)
        } catch {
            throw VaultArchiveError.invalidArchive(error.localizedDescription)
        }

        let canonicalParent = parentDir.standardizedFileURL.resolvingSymlinksInPath()
        let canonicalDestination = canonicalParent
            .appendingPathComponent(destinationFolder.lastPathComponent, isDirectory: true)
            .standardizedFileURL
        let destPrefix = canonicalDestination.path.hasSuffix("/")
            ? canonicalDestination.path
            : canonicalDestination.path + "/"

        var entryCount = 0
        var totalDeclaredBytes: UInt64 = 0

        for entry in archive {
            entryCount += 1
            if entryCount > Self.maxEntryCount {
                throw VaultArchiveError.archiveLimitExceeded("Archive contains more than \(Self.maxEntryCount) entries.")
            }

            try Self.validateEntry(entry, againstBaseURL: canonicalDestination, basePrefix: destPrefix)

            let (nextTotal, overflow) = totalDeclaredBytes.addingReportingOverflow(entry.uncompressedSize)
            if overflow || nextTotal > Self.maxTotalUncompressedBytes {
                throw VaultArchiveError.archiveLimitExceeded("Archive exceeds the 2 GiB uncompressed size limit.")
            }
            totalDeclaredBytes = nextTotal
        }

        let totalBytes = max(UInt64(1), totalDeclaredBytes)
        let totalCount = max(1, entryCount)

        return AsyncThrowingStream { continuation in
            let work = Task.detached(priority: .userInitiated) {
                let localFM = FileManager.default
                let stagingDir = canonicalParent.appendingPathComponent(
                    ".prism_extract_\(UUID().uuidString)",
                    isDirectory: true
                )
                var committed = false
                defer {
                    if !committed {
                        try? localFM.removeItem(at: stagingDir)
                    }
                }

                do {
                    try localFM.createDirectory(at: stagingDir, withIntermediateDirectories: true)
                    let canonicalStaging = stagingDir.standardizedFileURL.resolvingSymlinksInPath()
                    let stagingPrefix = canonicalStaging.path.hasSuffix("/")
                        ? canonicalStaging.path
                        : canonicalStaging.path + "/"

                    let reader = try Archive(url: sourceURL, accessMode: .read)
                    var extractedBytes: UInt64 = 0
                    var extractedCount = 0

                    for entry in reader {
                        if Task.isCancelled {
                            throw VaultArchiveError.cancelled
                        }

                        extractedCount += 1
                        if extractedCount > Self.maxEntryCount {
                            throw VaultArchiveError.archiveLimitExceeded("Archive contains more than \(Self.maxEntryCount) entries.")
                        }

                        let targetURL = try Self.validateEntry(
                            entry,
                            againstBaseURL: canonicalStaging,
                            basePrefix: stagingPrefix
                        )

                        if entry.type == .directory {
                            try localFM.createDirectory(at: targetURL, withIntermediateDirectories: true)
                        } else {
                            try localFM.createDirectory(
                                at: targetURL.deletingLastPathComponent(),
                                withIntermediateDirectories: true
                            )
                            if localFM.fileExists(atPath: targetURL.path) {
                                try localFM.removeItem(at: targetURL)
                            }
                            guard localFM.createFile(atPath: targetURL.path, contents: nil) else {
                                throw VaultArchiveError.invalidArchive("Unable to create extracted file at \(entry.path)")
                            }
                            let handle = try FileHandle(forWritingTo: targetURL)
                            defer { try? handle.close() }

                            _ = try reader.extract(entry, bufferSize: 64 * 1024, skipCRC32: false) { chunk in
                                if Task.isCancelled {
                                    throw VaultArchiveError.cancelled
                                }
                                let (nextBytes, overflow) = extractedBytes.addingReportingOverflow(UInt64(chunk.count))
                                if overflow || nextBytes > Self.maxTotalUncompressedBytes {
                                    throw VaultArchiveError.archiveLimitExceeded("Archive exceeds the 2 GiB uncompressed size limit.")
                                }
                                extractedBytes = nextBytes
                                try handle.write(contentsOf: chunk)
                            }
                        }

                        let byteProgress = Double(extractedBytes) / Double(totalBytes)
                        let countProgress = Double(extractedCount) / Double(totalCount)
                        continuation.yield(min(0.99, max(byteProgress, countProgress)))
                    }

                    // Atomically commit staging directory to final destination
                    if !localFM.fileExists(atPath: canonicalDestination.path) {
                        try localFM.moveItem(at: stagingDir, to: canonicalDestination)
                        committed = true
                    } else {
                        let existingItems = (try? localFM.contentsOfDirectory(atPath: canonicalDestination.path)) ?? []
                        if existingItems.isEmpty {
                            _ = try localFM.replaceItemAt(canonicalDestination, withItemAt: stagingDir)
                            committed = true
                        } else {
                            let stagedChildren = try localFM.contentsOfDirectory(
                                at: stagingDir,
                                includingPropertiesForKeys: nil
                            )
                            for child in stagedChildren {
                                let finalChild = canonicalDestination.appendingPathComponent(child.lastPathComponent)
                                if localFM.fileExists(atPath: finalChild.path) {
                                    try localFM.removeItem(at: finalChild)
                                }
                                try localFM.moveItem(at: child, to: finalChild)
                            }
                            try? localFM.removeItem(at: stagingDir)
                            committed = true
                        }
                    }

                    continuation.yield(1.0)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                work.cancel()
            }
        }
    }

    /// Compresses one or more files/folders into a `.zip` archive inside `directory`.
    public func compressItems(
        _ urls: [URL],
        archiveName: String,
        in directory: URL
    ) async throws -> URL {
        guard !urls.isEmpty else {
            throw VaultArchiveError.emptySelection
        }

        let cleanBase = archiveName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let finalName = cleanBase.lowercased().hasSuffix(".zip")
            ? cleanBase
            : "\(cleanBase.isEmpty ? "Archive" : cleanBase).zip"

        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        let canonicalDirectory = directory.standardizedFileURL.resolvingSymlinksInPath()
        var destinationURL = canonicalDirectory.appendingPathComponent(finalName)
        var counter = 2
        let stem = destinationURL.deletingPathExtension().lastPathComponent
        while fm.fileExists(atPath: destinationURL.path) {
            destinationURL = canonicalDirectory.appendingPathComponent("\(stem) (\(counter)).zip")
            counter += 1
        }

        let targetArchiveURL = destinationURL
        let canonicalArchivePath = targetArchiveURL.standardizedFileURL.resolvingSymlinksInPath().path
        let sourceURLs = urls

        return try await Task.detached(priority: .userInitiated) {
            let localFM = FileManager.default
            do {
                let archive = try Archive(url: targetArchiveURL, accessMode: .create)

                for itemURL in sourceURLs {
                    try Task.checkCancellation()
                    let canonicalItem = itemURL.standardizedFileURL.resolvingSymlinksInPath()
                    if canonicalItem.path == canonicalArchivePath {
                        continue
                    }

                    var isDir: ObjCBool = false
                    guard localFM.fileExists(atPath: canonicalItem.path, isDirectory: &isDir) else { continue }

                    if isDir.boolValue {
                        let baseName = canonicalItem.lastPathComponent
                        try archive.addEntry(
                            with: baseName + "/",
                            type: .directory,
                            uncompressedSize: Int64(0),
                            compressionMethod: .none,
                            provider: { _, _ in Data() }
                        )
                        if let enumerator = localFM.enumerator(
                            at: canonicalItem,
                            includingPropertiesForKeys: [.isDirectoryKey],
                            options: [.skipsHiddenFiles]
                        ) {
                            let allObjects = enumerator.allObjects.compactMap { $0 as? URL }
                            let basePrefix = canonicalItem.path.hasSuffix("/")
                                ? canonicalItem.path
                                : canonicalItem.path + "/"
                            for child in allObjects {
                                try Task.checkCancellation()
                                let canonicalChild = child.standardizedFileURL.resolvingSymlinksInPath()
                                if canonicalChild.path == canonicalArchivePath {
                                    continue
                                }
                                guard canonicalChild.path.hasPrefix(basePrefix) else { continue }
                                let rel = String(canonicalChild.path.dropFirst(basePrefix.count))
                                guard !rel.isEmpty else { continue }
                                let childIsDir = (try? canonicalChild.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                                if childIsDir {
                                    try archive.addEntry(
                                        with: "\(baseName)/\(rel)/",
                                        type: .directory,
                                        uncompressedSize: Int64(0),
                                        compressionMethod: .none,
                                        provider: { _, _ in Data() }
                                    )
                                } else {
                                    try archive.addEntry(
                                        with: "\(baseName)/\(rel)",
                                        fileURL: canonicalChild,
                                        compressionMethod: .deflate
                                    )
                                }
                            }
                        }
                    } else {
                        try archive.addEntry(
                            with: canonicalItem.lastPathComponent,
                            fileURL: canonicalItem,
                            compressionMethod: .deflate
                        )
                    }
                }
                return targetArchiveURL
            } catch {
                try? localFM.removeItem(at: targetArchiveURL)
                throw error
            }
        }.value
    }

    // MARK: - Validation Helpers

    @discardableResult
    private static func validateEntry(
        _ entry: Entry,
        againstBaseURL canonicalBase: URL,
        basePrefix: String
    ) throws -> URL {
        let entryPath = entry.path
        if entry.type == .symlink {
            throw VaultArchiveError.unsafeArchiveEntry(entryPath)
        }
        if entryPath.isEmpty || entryPath.hasPrefix("/") || entryPath.contains("\0") || entryPath.contains("\\") {
            throw VaultArchiveError.unsafeArchiveEntry(entryPath)
        }

        let components = entryPath.split(separator: "/")
        guard !components.isEmpty else {
            throw VaultArchiveError.unsafeArchiveEntry(entryPath)
        }
        for component in components {
            if component == "." || component == ".." {
                throw VaultArchiveError.unsafeArchiveEntry(entryPath)
            }
        }

        let candidate = canonicalBase.appendingPathComponent(entryPath).standardizedFileURL
        guard candidate.path.hasPrefix(basePrefix), candidate.path != canonicalBase.path else {
            throw VaultArchiveError.unsafeArchiveEntry(entryPath)
        }
        return candidate
    }
}
