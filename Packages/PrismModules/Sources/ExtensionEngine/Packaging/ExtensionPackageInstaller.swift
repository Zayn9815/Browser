import CryptoKit
import Foundation
import ZIPFoundation

public actor ExtensionPackageInstaller {
    public static let maxEntryCount = 2_000
    public static let maxUncompressedBytes: UInt64 = 50 * 1024 * 1024 // 50 MB

    public typealias DataFetcher = @Sendable (URL) async throws -> Data

    private let extensionsBaseDirectory: URL
    private let registryStore: ExtensionRegistryStore
    private let dataFetcher: DataFetcher

    public init(
        extensionsBaseDirectory: URL? = nil,
        registryStore: ExtensionRegistryStore? = nil,
        dataFetcher: DataFetcher? = nil
    ) {
        let baseDir = extensionsBaseDirectory ?? Self.defaultExtensionsDirectory()
        self.extensionsBaseDirectory = baseDir
        self.registryStore = registryStore ?? ExtensionRegistryStore(baseDirectory: baseDir)
        self.dataFetcher = dataFetcher ?? { url in
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw ExtensionEngineError.externalFetchFailed(
                    url: url.absoluteString,
                    detail: "HTTP \(http.statusCode)"
                )
            }
            return data
        }
    }

    public static func defaultExtensionsDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("PrismExtensions", isDirectory: true)
    }

    public func installPackage(at sourceURL: URL) async throws -> InstalledExtension {
        let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory) else {
            throw ExtensionEngineError.invalidArchive("Package not found at \(sourceURL.lastPathComponent).")
        }

        if isDirectory.boolValue {
            return try await installUnpackedFolder(at: sourceURL)
        }

        let lowerName = sourceURL.lastPathComponent.lowercased()
        if lowerName.hasSuffix(".user.js") {
            return try await installUserScript(at: sourceURL)
        }
        if lowerName.hasSuffix(".user.css") {
            return try await installUserStyle(at: sourceURL)
        }

        switch sourceURL.pathExtension.lowercased() {
        case "crx":
            let rawData = try Data(contentsOf: sourceURL)
            let unpacked = try CRXUnpacker.unpack(data: rawData)
            return try await installZIPData(unpacked.zipData, preferredID: unpacked.extensionID)
        case "zip", "prismext":
            return try await installZIPArchive(at: sourceURL, preferredID: nil)
        case "js":
            return try await installUserScript(at: sourceURL)
        case "css":
            return try await installUserStyle(at: sourceURL)
        default:
            throw ExtensionEngineError.unsupportedPackageFormat(sourceURL.pathExtension)
        }
    }

    // MARK: - Archive Extraction (Zip-Slip, Symlink, 2,000-entry & 50 MB Streaming Caps)

    private func installZIPData(_ zipData: Data, preferredID: String?) async throws -> InstalledExtension {
        let tempZip = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism_ext_\(UUID().uuidString).zip")
        try zipData.write(to: tempZip, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempZip) }
        return try await installZIPArchive(at: tempZip, preferredID: preferredID)
    }

    private func installZIPArchive(at archiveURL: URL, preferredID: String?) async throws -> InstalledExtension {
        let fm = FileManager.default
        try fm.createDirectory(at: extensionsBaseDirectory, withIntermediateDirectories: true)

        let stagingDir = extensionsBaseDirectory.appendingPathComponent(
            ".staging_\(UUID().uuidString)",
            isDirectory: true
        )
        var committed = false
        defer {
            if !committed {
                try? fm.removeItem(at: stagingDir)
            }
        }

        try Self.extractArchiveSafely(from: archiveURL, to: stagingDir)
        let extensionRoot = Self.resolveManifestRoot(in: stagingDir)
        let manifestURL = extensionRoot.appendingPathComponent("manifest.json")
        let manifest = try ManifestParser.parse(fileURL: manifestURL)

        let extID = preferredID ?? Self.deterministicID(seed: "\(manifest.name):\(manifest.version):\(UUID().uuidString)")
        let finalDir = extensionsBaseDirectory.appendingPathComponent(extID, isDirectory: true)
        if fm.fileExists(atPath: finalDir.path) {
            try fm.removeItem(at: finalDir)
        }
        try fm.moveItem(at: extensionRoot, to: finalDir)
        committed = (extensionRoot == stagingDir)
        if !committed {
            try? fm.removeItem(at: stagingDir)
            committed = true
        }

        let record = InstalledExtension(
            id: extID,
            kind: .webExtension,
            name: manifest.name,
            version: manifest.version,
            description: manifest.description ?? "",
            isEnabled: true,
            rootDirectoryPath: finalDir.path,
            manifest: manifest,
            grantedPermissions: manifest.allRequestedPermissions,
            dnrRuleCount: 0,
            hasBackgroundPage: manifest.background?.hasBackgroundTarget ?? false,
            popupPath: Self.normalizeOptionalRelativePath(manifest.effectiveAction?.defaultPopup),
            optionsPath: Self.normalizeOptionalRelativePath(manifest.effectiveOptionsPath),
            iconPath: Self.normalizeOptionalRelativePath(manifest.effectiveAction?.defaultIcon?.preferredPath ?? manifest.preferredIconPath),
            hostAccessMode: .onAllSites
        )

        try await registryStore.upsert(record)
        return record
    }

    public static func extractArchiveSafely(from archiveURL: URL, to destinationDir: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)

        let archive: Archive
        do {
            archive = try Archive(url: archiveURL, accessMode: .read)
        } catch {
            throw ExtensionEngineError.invalidArchive(error.localizedDescription)
        }

        let canonicalDest = destinationDir.standardizedFileURL.resolvingSymlinksInPath()
        let destPrefix = canonicalDest.path.hasSuffix("/") ? canonicalDest.path : canonicalDest.path + "/"

        var entryCount = 0
        var totalStreamedBytes: UInt64 = 0

        for entry in archive {
            entryCount += 1
            if entryCount > maxEntryCount {
                throw ExtensionEngineError.archiveEntryLimitExceeded(maxEntryCount)
            }

            if entry.type == .symlink {
                throw ExtensionEngineError.symlinkNotAllowed(entry.path)
            }

            let targetURL = try validateEntryPath(
                entry.path,
                againstBaseURL: canonicalDest,
                basePrefix: destPrefix,
                isDirectory: entry.type == .directory
            )

            if entry.type == .directory {
                try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
                continue
            }

            let (declaredNext, declaredOverflow) = totalStreamedBytes.addingReportingOverflow(entry.uncompressedSize)
            if declaredOverflow || declaredNext > maxUncompressedBytes {
                throw ExtensionEngineError.archiveSizeLimitExceeded(maxUncompressedBytes)
            }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: targetURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: targetURL)
            defer { try? handle.close() }

            var entryStreamed: UInt64 = 0
            _ = try archive.extract(entry, bufferSize: 32 * 1024) { chunk in
                let chunkBytes = UInt64(chunk.count)
                let (nextTotal, overflow) = totalStreamedBytes.addingReportingOverflow(chunkBytes)
                if overflow || nextTotal > maxUncompressedBytes {
                    throw ExtensionEngineError.archiveSizeLimitExceeded(maxUncompressedBytes)
                }
                totalStreamedBytes = nextTotal
                entryStreamed += chunkBytes
                try handle.write(contentsOf: chunk)
            }
        }
    }

    public static func validateEntryPath(
        _ rawPath: String,
        againstBaseURL baseURL: URL,
        basePrefix: String,
        isDirectory: Bool
    ) throws -> URL {
        if rawPath.isEmpty || rawPath.contains("\0") || rawPath.hasPrefix("/") || rawPath.contains("\\") {
            throw ExtensionEngineError.unsafeArchivePath(rawPath)
        }

        let components = rawPath.split(separator: "/", omittingEmptySubsequences: false)
        for component in components {
            if component == ".." {
                throw ExtensionEngineError.unsafeArchivePath(rawPath)
            }
        }

        let cleaned = rawPath.hasSuffix("/") ? String(rawPath.dropLast()) : rawPath
        let targetURL = baseURL.appendingPathComponent(cleaned, isDirectory: isDirectory).standardizedFileURL
        let targetPath = targetURL.path
        guard targetPath == baseURL.path || targetPath.hasPrefix(basePrefix) else {
            throw ExtensionEngineError.unsafeArchivePath(rawPath)
        }
        return targetURL
    }

    // MARK: - Unpacked Folder

    private func installUnpackedFolder(at folderURL: URL) async throws -> InstalledExtension {
        let fm = FileManager.default
        let resolvedRoot = Self.resolveManifestRoot(in: folderURL)
        let manifest = try ManifestParser.parse(fileURL: resolvedRoot.appendingPathComponent("manifest.json"))

        let extID = Self.deterministicID(seed: "\(manifest.name):\(manifest.version):\(UUID().uuidString)")
        let finalDir = extensionsBaseDirectory.appendingPathComponent(extID, isDirectory: true)
        try fm.createDirectory(at: finalDir, withIntermediateDirectories: true)

        guard let enumerator = fm.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey, .isDirectoryKey],
            options: []
        ) else {
            throw ExtensionEngineError.invalidArchive("Unable to enumerate unpacked extension folder.")
        }

        var count = 0
        var totalBytes: UInt64 = 0
        let resolvedCanonicalRoot = resolvedRoot.standardizedFileURL.resolvingSymlinksInPath()
        let rootPath = resolvedCanonicalRoot.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

        while let itemURL = enumerator.nextObject() as? URL {
            let name = itemURL.lastPathComponent
            if name == "__MACOSX" {
                enumerator.skipDescendants()
                continue
            }
            if name == ".DS_Store" {
                continue
            }
            count += 1
            if count > Self.maxEntryCount {
                try? fm.removeItem(at: finalDir)
                throw ExtensionEngineError.archiveEntryLimitExceeded(Self.maxEntryCount)
            }
            let values = try itemURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey, .isDirectoryKey])
            if values.isSymbolicLink == true {
                try? fm.removeItem(at: finalDir)
                throw ExtensionEngineError.symlinkNotAllowed(itemURL.lastPathComponent)
            }
            let itemPath = itemURL.standardizedFileURL.resolvingSymlinksInPath().path
            guard itemPath.hasPrefix(rootPrefix) else { continue }
            let relative = String(itemPath.dropFirst(rootPrefix.count))
            let destURL = finalDir.appendingPathComponent(relative, isDirectory: values.isDirectory == true)

            if values.isDirectory == true {
                try fm.createDirectory(at: destURL, withIntermediateDirectories: true)
            } else if values.isRegularFile == true {
                let size = UInt64(max(0, values.fileSize ?? 0))
                let (nextTotal, overflow) = totalBytes.addingReportingOverflow(size)
                if overflow || nextTotal > Self.maxUncompressedBytes {
                    try? fm.removeItem(at: finalDir)
                    throw ExtensionEngineError.archiveSizeLimitExceeded(Self.maxUncompressedBytes)
                }
                totalBytes = nextTotal
                try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: itemURL, to: destURL)
            }
        }

        let record = InstalledExtension(
            id: extID,
            kind: .webExtension,
            name: manifest.name,
            version: manifest.version,
            description: manifest.description ?? "",
            isEnabled: true,
            rootDirectoryPath: finalDir.path,
            manifest: manifest,
            grantedPermissions: manifest.allRequestedPermissions,
            hasBackgroundPage: manifest.background?.hasBackgroundTarget ?? false,
            popupPath: Self.normalizeOptionalRelativePath(manifest.effectiveAction?.defaultPopup),
            optionsPath: Self.normalizeOptionalRelativePath(manifest.effectiveOptionsPath),
            iconPath: Self.normalizeOptionalRelativePath(manifest.effectiveAction?.defaultIcon?.preferredPath ?? manifest.preferredIconPath),
            hostAccessMode: .onAllSites,
            isUnpackedDev: true
        )
        try await registryStore.upsert(record)
        return record
    }

    // MARK: - UserScript (.user.js) with Offline @require/@resource + SRI

    private func installUserScript(at sourceURL: URL) async throws -> InstalledExtension {
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        var metadata = try UserScriptParser.parse(source: source, defaultFileName: sourceURL.lastPathComponent)

        let extID = Self.deterministicID(seed: "userscript:\(metadata.namespace ?? ""):\(metadata.name)")
        let finalDir = extensionsBaseDirectory.appendingPathComponent(extID, isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: finalDir.path) {
            try fm.removeItem(at: finalDir)
        }
        try fm.createDirectory(at: finalDir, withIntermediateDirectories: true)

        let requiresDir = finalDir.appendingPathComponent("requires", isDirectory: true)
        let resourcesDir = finalDir.appendingPathComponent("resources", isDirectory: true)

        if !metadata.requires.isEmpty {
            try fm.createDirectory(at: requiresDir, withIntermediateDirectories: true)
            for idx in metadata.requires.indices {
                let req = metadata.requires[idx]
                guard let remoteURL = URL(string: req.url) else {
                    throw ExtensionEngineError.externalFetchFailed(url: req.url, detail: "Invalid @require URL")
                }
                let data = try await dataFetcher(remoteURL)
                try Self.verifySRI(data: data, expectedSHA256Hex: req.sha256Hex, url: req.url)
                let fileName = "require_\(idx).js"
                try data.write(to: requiresDir.appendingPathComponent(fileName), options: .atomic)
                metadata.requires[idx].localFileName = "requires/\(fileName)"
            }
        }

        if !metadata.resources.isEmpty {
            try fm.createDirectory(at: resourcesDir, withIntermediateDirectories: true)
            for idx in metadata.resources.indices {
                let res = metadata.resources[idx]
                guard let remoteURL = URL(string: res.url) else {
                    throw ExtensionEngineError.externalFetchFailed(url: res.url, detail: "Invalid @resource URL")
                }
                let data = try await dataFetcher(remoteURL)
                try Self.verifySRI(data: data, expectedSHA256Hex: res.sha256Hex, url: res.url)
                let safeName = res.name.replacingOccurrences(of: "/", with: "_")
                let fileName = "res_\(idx)_\(safeName)"
                try data.write(to: resourcesDir.appendingPathComponent(fileName), options: .atomic)
                metadata.resources[idx].localFileName = "resources/\(fileName)"
            }
        }

        let scriptDest = finalDir.appendingPathComponent(metadata.scriptFileName)
        try Data(source.utf8).write(to: scriptDest, options: .atomic)

        let record = InstalledExtension(
            id: extID,
            kind: .userScript,
            name: metadata.name,
            version: metadata.version,
            description: metadata.description ?? "",
            isEnabled: true,
            rootDirectoryPath: finalDir.path,
            userScript: metadata,
            grantedPermissions: metadata.grants,
            hostAccessMode: .onAllSites
        )
        try await registryStore.upsert(record)
        return record
    }

    // MARK: - UserStyle (.user.css)

    private func installUserStyle(at sourceURL: URL) async throws -> InstalledExtension {
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let metadata = try UserStyleParser.parse(source: source, defaultFileName: sourceURL.lastPathComponent)

        let extID = Self.deterministicID(seed: "userstyle:\(metadata.namespace ?? ""):\(metadata.name)")
        let finalDir = extensionsBaseDirectory.appendingPathComponent(extID, isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: finalDir.path) {
            try fm.removeItem(at: finalDir)
        }
        try fm.createDirectory(at: finalDir, withIntermediateDirectories: true)
        try Data(source.utf8).write(to: finalDir.appendingPathComponent(metadata.styleFileName), options: .atomic)

        let record = InstalledExtension(
            id: extID,
            kind: .userStyle,
            name: metadata.name,
            version: metadata.version,
            description: metadata.description ?? "",
            isEnabled: true,
            rootDirectoryPath: finalDir.path,
            userStyle: metadata,
            hostAccessMode: .onAllSites
        )
        try await registryStore.upsert(record)
        return record
    }

    public static func verifySRI(data: Data, expectedSHA256Hex: String?, url: String) throws {
        guard let expected = expectedSHA256Hex?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !expected.isEmpty
        else {
            return
        }
        let digest = SHA256.hash(data: data)
        let actualHex = digest.map { String(format: "%02x", $0) }.joined()
        if actualHex != expected {
            throw ExtensionEngineError.sriVerificationFailed(url: url)
        }
    }

    private static func normalizeOptionalRelativePath(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        while cleaned.hasPrefix("./") {
            cleaned = String(cleaned.dropFirst(2))
        }
        while cleaned.hasPrefix("/") {
            cleaned = String(cleaned.dropFirst())
        }
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func resolveManifestRoot(in directory: URL) -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: directory.appendingPathComponent("manifest.json").path) {
            return directory
        }

        var queue: [(url: URL, depth: Int)] = [(directory, 0)]
        while !queue.isEmpty {
            let (current, depth) = queue.removeFirst()
            guard depth < 3 else { continue }
            guard let children = try? fm.contentsOfDirectory(
                at: current,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            let subdirs = children.filter { url in
                guard url.lastPathComponent != "__MACOSX" else { return false }
                return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            }

            for subdir in subdirs {
                if fm.fileExists(atPath: subdir.appendingPathComponent("manifest.json").path) {
                    return subdir
                }
                queue.append((subdir, depth + 1))
            }
        }

        return directory
    }

    private static func deterministicID(seed: String) -> String {
        let digest = SHA256.hash(data: Data(seed.utf8))
        return CRXUnpacker.encodeExtensionID(from16ByteDigest: Data(digest.prefix(16)))
    }
}
