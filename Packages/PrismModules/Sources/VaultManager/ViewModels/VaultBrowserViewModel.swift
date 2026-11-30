import Foundation
import Observation
import Photos
import PhotosUI
import PrismCore
import SwiftUI

public enum VaultSortOrder: String, CaseIterable, Identifiable, Sendable {
    case dateDescending = "Newest"
    case nameAscending = "Name"
    case sizeDescending = "Size"
    case kindAscending = "Kind"

    public var id: String { rawValue }
}

/// Streams picked photos and large 4K videos straight to disk via `FileRepresentation` (zero RAM spike).
internal struct VaultTransferableMedia: Transferable {
    let tempFileURL: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { received in
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("PrismVaultImport", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let originalName = received.file.lastPathComponent
            let dest = tempDir.appendingPathComponent("\(UUID().uuidString)_\(originalName)")
            if FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: received.file, to: dest)
            return VaultTransferableMedia(tempFileURL: dest)
        }
    }
}

@Observable
@MainActor
public final class VaultBrowserViewModel {
    public let fileService: VaultFileService
    public let authService: BiometricAuthService
    public let audioCenter: BackgroundAudioCenter

    public var isPrivateMode = false
    public var currentRelativePath = ""
    public var entries: [VaultEntryItem] = []
    public var searchText = ""
    public var sortOrder: VaultSortOrder = .dateDescending
    public var isSelecting = false
    public var selectedIDs: Set<String> = []
    public var freeStorageLabel = ""

    public var showNewFolderAlert = false
    public var newFolderName = ""
    public var renamingItem: VaultEntryItem?
    public var renameText = ""
    public var movingItem: VaultEntryItem?
    public var availableFolders: [VaultEntryItem] = []
    public var showPINSetupSheet = false

    // Confirmation dialogs
    public var pendingDeleteItem: VaultEntryItem?
    public var showDeleteSelectedConfirm = false
    public var pendingExtractItem: VaultEntryItem?

    // Import & Cross-Vault Move state
    public var showPhotosPicker = false
    public var pickedPhotoItems: [PhotosPickerItem] = []
    public var showFileImporter = false
    public var showOppositeVaultPicker = false
    public var oppositeVaultEntries: [VaultEntryItem] = []
    public var pendingPhotoAssetIDsToDelete: [String] = []
    public var showDeleteOriginalsPrompt = false

    public var archiveProgress: Double?
    public var archiveStatusMessage: String?
    public var statusBanner: String?
    public var errorBanner: String?

    public init(
        fileService: VaultFileService = .shared,
        authService: BiometricAuthService = .shared,
        audioCenter: BackgroundAudioCenter = .shared
    ) {
        self.fileService = fileService
        self.authService = authService
        self.audioCenter = audioCenter
    }

    public var filteredEntries: [VaultEntryItem] {
        let base: [VaultEntryItem]
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            base = entries
        } else {
            let query = searchText.lowercased()
            base = entries.filter { $0.name.lowercased().contains(query) }
        }
        return base.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            switch sortOrder {
            case .dateDescending:
                return lhs.modifiedAt > rhs.modifiedAt
            case .nameAscending:
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .sizeDescending:
                return lhs.byteSize > rhs.byteSize
            case .kindAscending:
                return lhs.kind.rawValue < rhs.kind.rawValue
            }
        }
    }

    public var breadcrumbSegments: [String] {
        currentRelativePath.split(separator: "/").map(String.init)
    }

    public var isUnlockedForCurrentMode: Bool {
        !isPrivateMode || authService.isPrivateUnlocked
    }

    public var reloadTaskKey: String {
        "\(isPrivateMode)-\(currentRelativePath)-\(authService.isPrivateUnlocked)"
    }

    public func handleVaultModeChanged() {
        currentRelativePath = ""
        selectedIDs.removeAll()
        isSelecting = false
    }

    public func toggleSelection(for item: VaultEntryItem) {
        if selectedIDs.contains(item.id) {
            selectedIDs.remove(item.id)
        } else {
            selectedIDs.insert(item.id)
        }
    }

    public func navigateUp() {
        var parts = breadcrumbSegments
        guard !parts.isEmpty else { return }
        parts.removeLast()
        currentRelativePath = parts.joined(separator: "/")
    }

    public func reloadDirectory() async {
        if isPrivateMode && !authService.isPrivateUnlocked {
            entries = []
            return
        }
        errorBanner = nil
        do {
            entries = try await fileService.listDirectory(relativePath: currentRelativePath, isPrivate: isPrivateMode)
            let freeBytes = try fileService.availableDiskBytes()
            freeStorageLabel = ByteCountFormatter.string(fromByteCount: freeBytes, countStyle: .file)
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func createFolder() async {
        do {
            _ = try await fileService.createFolder(
                named: newFolderName,
                inRelativePath: currentRelativePath,
                isPrivate: isPrivateMode
            )
            await reloadDirectory()
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func commitRename() async {
        guard let item = renamingItem else { return }
        renamingItem = nil
        do {
            _ = try await fileService.renameItem(
                relativePath: item.relativePath,
                to: renameText,
                isPrivate: isPrivateMode
            )
            await reloadDirectory()
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func prepareMoveSheet(for item: VaultEntryItem) async {
        availableFolders = (try? await fileService.listAllFolders(isPrivate: isPrivateMode)) ?? []
        movingItem = item
    }

    public func commitMove(item: VaultEntryItem, targetFolder: String) async {
        movingItem = nil
        do {
            _ = try await fileService.moveItem(
                relativePath: item.relativePath,
                toFolderRelativePath: targetFolder,
                isPrivate: isPrivateMode
            )
            await reloadDirectory()
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func deleteItem(_ item: VaultEntryItem) async {
        do {
            try await fileService.deleteVaultFile(relativePath: item.relativePath, isPrivate: isPrivateMode)
            await reloadDirectory()
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func deleteSelected() async {
        let targets = entries.filter { selectedIDs.contains($0.id) }
        for item in targets {
            try? await fileService.deleteVaultFile(relativePath: item.relativePath, isPrivate: isPrivateMode)
        }
        selectedIDs.removeAll()
        isSelecting = false
        await reloadDirectory()
    }

    public func compressSelected() async {
        let targets = entries.filter { selectedIDs.contains($0.id) }.map(\.url)
        guard !targets.isEmpty else { return }
        archiveStatusMessage = "Compressing \(targets.count) item(s)…"
        archiveProgress = 0.25
        do {
            let root = try fileService.vaultRootURL(isPrivate: isPrivateMode)
            let currentDir = currentRelativePath.isEmpty
                ? root
                : root.appendingPathComponent(currentRelativePath, isDirectory: true)
            _ = try await fileService.compressItems(targets, archiveName: "PrismArchive", in: currentDir)
            archiveProgress = 1.0
            selectedIDs.removeAll()
            isSelecting = false
            await reloadDirectory()
        } catch {
            errorBanner = error.localizedDescription
        }
        archiveProgress = nil
        archiveStatusMessage = nil
    }

    public func extractItem(_ item: VaultEntryItem) async {
        archiveStatusMessage = "Extracting \(item.name)…"
        archiveProgress = 0.0
        do {
            let destFolder = item.url.deletingLastPathComponent()
                .appendingPathComponent(item.url.deletingPathExtension().lastPathComponent, isDirectory: true)
            let stream = try await fileService.extractArchive(at: item.url, destinationFolder: destFolder)
            for try await fraction in stream {
                archiveProgress = fraction
            }
            await reloadDirectory()
        } catch {
            errorBanner = error.localizedDescription
        }
        archiveProgress = nil
        archiveStatusMessage = nil
    }

    public func importPickedPhotos(_ items: [PhotosPickerItem]) async {
        pickedPhotoItems = []
        errorBanner = nil
        statusBanner = nil
        archiveStatusMessage = "Importing \(items.count) media item(s)…"
        archiveProgress = 0.05

        var importedCount = 0
        var assetIDs: [String] = []
        let total = Double(max(1, items.count))

        for (index, pickerItem) in items.enumerated() {
            do {
                if let transferable = try await pickerItem.loadTransferable(type: VaultTransferableMedia.self) {
                    let rawName = transferable.tempFileURL.lastPathComponent
                    let cleanName: String
                    if let underscoreIdx = rawName.firstIndex(of: "_"),
                       rawName.distance(from: rawName.startIndex, to: underscoreIdx) == 36 {
                        cleanName = String(rawName[rawName.index(after: underscoreIdx)...])
                    } else {
                        cleanName = rawName
                    }
                    _ = try await fileService.importExternalFile(
                        from: transferable.tempFileURL,
                        preferredFilename: cleanName,
                        intoFolderRelativePath: currentRelativePath,
                        isPrivate: isPrivateMode,
                        deleteSourceIfTemporary: true
                    )
                    importedCount += 1
                    if let assetID = pickerItem.itemIdentifier {
                        assetIDs.append(assetID)
                    }
                }
            } catch {
                errorBanner = error.localizedDescription
                PrismLogCenter.record(.error, category: .vault, "Photo import failed: \(error.localizedDescription)")
            }
            archiveProgress = Double(index + 1) / total
        }

        archiveProgress = nil
        archiveStatusMessage = nil
        await reloadDirectory()

        if importedCount > 0 {
            showTemporaryStatus("Imported \(importedCount) item(s) to \(isPrivateMode ? "Private Vault" : "Files Vault")")
            if isPrivateMode && !assetIDs.isEmpty {
                pendingPhotoAssetIDsToDelete = assetIDs
                showDeleteOriginalsPrompt = true
            }
        }
    }

    public func importExternalFiles(_ urls: [URL]) async {
        errorBanner = nil
        statusBanner = nil
        archiveStatusMessage = "Importing \(urls.count) file(s)…"
        archiveProgress = 0.05

        var importedCount = 0
        let total = Double(max(1, urls.count))

        for (index, url) in urls.enumerated() {
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            do {
                _ = try await fileService.importExternalFile(
                    from: url,
                    preferredFilename: url.lastPathComponent,
                    intoFolderRelativePath: currentRelativePath,
                    isPrivate: isPrivateMode,
                    deleteSourceIfTemporary: false
                )
                importedCount += 1
            } catch {
                errorBanner = error.localizedDescription
                PrismLogCenter.record(.error, category: .vault, "File import failed: \(error.localizedDescription)")
            }
            archiveProgress = Double(index + 1) / total
        }

        archiveProgress = nil
        archiveStatusMessage = nil
        await reloadDirectory()

        if importedCount > 0 {
            showTemporaryStatus("Imported \(importedCount) file(s) to \(isPrivateMode ? "Private Vault" : "Files Vault")")
        }
    }

    public func openOppositeVaultPicker() async {
        let sourceIsPrivate = !isPrivateMode
        if sourceIsPrivate && !authService.isPrivateUnlocked {
            let ok = await authService.authenticate()
            guard ok else { return }
        }
        oppositeVaultEntries = (try? await fileService.listDirectory(relativePath: "", isPrivate: sourceIsPrivate)) ?? []
        showOppositeVaultPicker = true
    }

    public func moveAcrossVaults(items: [VaultEntryItem], toPrivate: Bool) async {
        guard !items.isEmpty else { return }
        if toPrivate && !authService.isPrivateUnlocked {
            let ok = await authService.authenticate()
            guard ok else { return }
        }
        errorBanner = nil
        var movedCount = 0
        for item in items {
            do {
                _ = try await fileService.moveAcrossVaults(
                    relativePath: item.relativePath,
                    fromPrivate: item.isPrivate,
                    toPrivate: toPrivate,
                    destinationFolderRelativePath: toPrivate == isPrivateMode ? currentRelativePath : ""
                )
                movedCount += 1
            } catch {
                errorBanner = error.localizedDescription
                PrismLogCenter.record(.error, category: .vault, "Cross-vault move failed: \(error.localizedDescription)")
            }
        }
        selectedIDs.removeAll()
        isSelecting = false
        await reloadDirectory()
        if movedCount > 0 {
            showTemporaryStatus("Moved \(movedCount) item(s) to \(toPrivate ? "Private Vault" : "Files Vault")")
        }
    }

    public func deleteOriginalPhotoAssets(identifiers: [String]) async {
        guard !identifiers.isEmpty else { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            errorBanner = "Photos permission required to delete original items."
            return
        }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        guard assets.count > 0 else { return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets)
            }
            showTemporaryStatus("Removed original item(s) from iOS Photos")
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func saveToPhotoLibrary(_ item: VaultEntryItem) async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            errorBanner = "Allow Photos access in iOS Settings to save media."
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                if item.kind == .video {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: item.url)
                } else {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: item.url)
                }
            }
            showTemporaryStatus("Saved \(item.name) to iOS Photos")
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func showTemporaryStatus(_ message: String) {
        statusBanner = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.0))
            if statusBanner == message {
                statusBanner = nil
            }
        }
    }

    public static func iconName(for item: VaultEntryItem) -> String {
        if item.isDirectory { return "folder.fill" }
        switch item.kind {
        case .video: return "film.fill"
        case .audio: return "music.note"
        case .archive: return "doc.zipper"
        case .document: return "doc.text.fill"
        case .image: return "photo.fill"
        case .webArchive: return "globe"
        case .binary: return "doc.fill"
        }
    }
}
