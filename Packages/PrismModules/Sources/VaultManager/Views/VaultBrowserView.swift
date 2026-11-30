import PhotosUI
import PrismCore
import SwiftUI
import UniformTypeIdentifiers

public struct VaultBrowserView: View {
    @State private var viewModel: VaultBrowserViewModel
    @State private var themeEngine = PrismThemeEngine.shared
    private let onPlayMediaFile: ((URL, String) -> Void)?
    private let onDismiss: (() -> Void)?

    public init(
        fileService: VaultFileService = .shared,
        authService: BiometricAuthService = .shared,
        audioCenter: BackgroundAudioCenter = .shared,
        onPlayMediaFile: ((URL, String) -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self._viewModel = State(
            initialValue: VaultBrowserViewModel(
                fileService: fileService,
                authService: authService,
                audioCenter: audioCenter
            )
        )
        self.onPlayMediaFile = onPlayMediaFile
        self.onDismiss = onDismiss
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        NavigationStack {
            applySheetModifiers(
                to: applyDialogModifiers(
                    to: applyAlertModifiers(
                        to: applyImportModifiers(
                            to: vaultMainContent(tokens: tokens)
                        )
                    )
                ),
                tokens: tokens
            )
        }
        .tint(tokens.accent)
    }

    @ViewBuilder
    private func vaultMainContent(tokens: PrismThemeTokens) -> some View {
        VStack(spacing: 0) {
            // Pinned ABOVE VaultLockOverlayView so users are never trapped in a locked Private Vault
            Picker("Vault Space", selection: $viewModel.isPrivateMode) {
                Text("Files Vault").tag(false)
                Text("Private Vault").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 6)
            .onChange(of: viewModel.isPrivateMode) { _, _ in
                viewModel.handleVaultModeChanged()
            }

            if viewModel.isPrivateMode && !viewModel.authService.isPrivateUnlocked {
                VaultLockOverlayView(
                    authService: viewModel.authService,
                    title: "Private Vault Locked",
                    subtitle: "Authenticate with Face ID, Touch ID, or Passcode to access Private Vault."
                )
            } else {
                vaultContentList(tokens: tokens)
            }
        }
        .background(PrismThemeBackdropView())
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationTitle(viewModel.isPrivateMode ? "Private Vault" : "Vault")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $viewModel.searchText, prompt: "Search files & folders")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !viewModel.currentRelativePath.isEmpty {
                    Button {
                        viewModel.navigateUp()
                    } label: {
                        Label("Up", systemImage: "chevron.left")
                    }
                } else if viewModel.isPrivateMode && viewModel.authService.isPrivateUnlocked {
                    Button {
                        viewModel.authService.lock()
                    } label: {
                        Label("Lock", systemImage: "lock.fill")
                    }
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                if viewModel.isUnlockedForCurrentMode {
                    importMenuButton
                }

                sortAndOptionsMenu

                if viewModel.isUnlockedForCurrentMode {
                    Button(viewModel.isSelecting ? "Cancel" : "Select") {
                        withAnimation(.snappy) {
                            viewModel.isSelecting.toggle()
                            if !viewModel.isSelecting {
                                viewModel.selectedIDs.removeAll()
                            }
                        }
                    }
                }

                if let onDismiss {
                    Button("Done", action: onDismiss)
                        .fontWeight(.semibold)
                }
            }
        }
        .task(id: viewModel.reloadTaskKey) {
            await viewModel.reloadDirectory()
        }
    }

    @ViewBuilder
    private func applyImportModifiers<Content: View>(to content: Content) -> some View {
        content
            .photosPicker(
                isPresented: $viewModel.showPhotosPicker,
                selection: $viewModel.pickedPhotoItems,
                maxSelectionCount: 25,
                matching: .any(of: [.images, .videos]),
                photoLibrary: .shared()
            )
            .onChange(of: viewModel.pickedPhotoItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                Task { await viewModel.importPickedPhotos(newItems) }
            }
            .fileImporter(
                isPresented: $viewModel.showFileImporter,
                allowedContentTypes: [.item],
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    Task { await viewModel.importExternalFiles(urls) }
                case .failure(let error):
                    viewModel.errorBanner = error.localizedDescription
                }
            }
    }

    @ViewBuilder
    private func applyAlertModifiers<Content: View>(to content: Content) -> some View {
        let originalsCount = viewModel.pendingPhotoAssetIDsToDelete.count
        let renameBinding = Binding<Bool>(
            get: { viewModel.renamingItem != nil },
            set: { if !$0 { viewModel.renamingItem = nil } }
        )

        content
            .alert("Delete Originals from iOS Photos?", isPresented: $viewModel.showDeleteOriginalsPrompt) {
                Button("Delete Originals", role: .destructive) {
                    let ids = viewModel.pendingPhotoAssetIDsToDelete
                    viewModel.pendingPhotoAssetIDsToDelete = []
                    Task { await viewModel.deleteOriginalPhotoAssets(identifiers: ids) }
                }
                Button("Keep in Photos", role: .cancel) {
                    viewModel.pendingPhotoAssetIDsToDelete = []
                }
            } message: {
                Text("Your \(originalsCount) item(s) have been safely copied into Private Vault. Remove the original copies from iOS Photos?")
            }
            .alert("New Folder", isPresented: $viewModel.showNewFolderAlert) {
                TextField("Folder name", text: $viewModel.newFolderName)
                Button("Create") {
                    Task { await viewModel.createFolder() }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename Item", isPresented: renameBinding) {
                TextField("New name", text: $viewModel.renameText)
                Button("Rename") {
                    Task { await viewModel.commitRename() }
                }
                Button("Cancel", role: .cancel) { viewModel.renamingItem = nil }
            }
    }

    @ViewBuilder
    private func applyDialogModifiers<Content: View>(to content: Content) -> some View {
        let deleteItemBinding = Binding<Bool>(
            get: { viewModel.pendingDeleteItem != nil },
            set: { if !$0 { viewModel.pendingDeleteItem = nil } }
        )
        let extractItemBinding = Binding<Bool>(
            get: { viewModel.pendingExtractItem != nil },
            set: { if !$0 { viewModel.pendingExtractItem = nil } }
        )
        let deleteSelectedTitle = "Delete \(viewModel.selectedIDs.count) selected item(s)?"
        let activeVaultName = viewModel.isPrivateMode ? "Private Vault" : "Files Vault"

        content
            .confirmationDialog(
                "Delete item?",
                isPresented: deleteItemBinding,
                titleVisibility: .visible,
                presenting: viewModel.pendingDeleteItem
            ) { item in
                Button("Delete", role: .destructive) {
                    viewModel.pendingDeleteItem = nil
                    Task { await viewModel.deleteItem(item) }
                }
                Button("Cancel", role: .cancel) {
                    viewModel.pendingDeleteItem = nil
                }
            } message: { item in
                Text("This permanently deletes “\(item.name)” from \(item.isPrivate ? "Private Vault" : "Files Vault").")
            }
            .confirmationDialog(
                deleteSelectedTitle,
                isPresented: $viewModel.showDeleteSelectedConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete Selected", role: .destructive) {
                    Task { await viewModel.deleteSelected() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently removes the selected items from \(activeVaultName).")
            }
            .confirmationDialog(
                "Extract archive?",
                isPresented: extractItemBinding,
                titleVisibility: .visible,
                presenting: viewModel.pendingExtractItem
            ) { item in
                Button("Extract Here") {
                    viewModel.pendingExtractItem = nil
                    Task { await viewModel.extractItem(item) }
                }
                Button("Cancel", role: .cancel) {
                    viewModel.pendingExtractItem = nil
                }
            } message: { item in
                Text("Extract “\(item.name)” into a new folder in the current directory?")
            }
    }

    @ViewBuilder
    private func applySheetModifiers<Content: View>(to content: Content, tokens: PrismThemeTokens) -> some View {
        content
            .sheet(isPresented: $viewModel.showPINSetupSheet) {
                NavigationStack {
                    VaultPINSetupView(authService: viewModel.authService)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") {
                                    viewModel.showPINSetupSheet = false
                                }
                                .fontWeight(.semibold)
                            }
                        }
                }
                .prismThemedSheetChrome()
            }
            .sheet(item: $viewModel.movingItem) { item in
                VaultFolderPickerSheet(
                    item: item,
                    isPrivateMode: viewModel.isPrivateMode,
                    availableFolders: viewModel.availableFolders,
                    onSelectFolder: { targetFolder in
                        Task { await viewModel.commitMove(item: item, targetFolder: targetFolder) }
                    },
                    onMoveAcrossVaults: {
                        viewModel.movingItem = nil
                        Task { await viewModel.moveAcrossVaults(items: [item], toPrivate: !item.isPrivate) }
                    },
                    onCancel: {
                        viewModel.movingItem = nil
                    }
                )
            }
            .sheet(isPresented: $viewModel.showOppositeVaultPicker) {
                VaultCrossMoveSheet(
                    isPrivateMode: viewModel.isPrivateMode,
                    entries: viewModel.oppositeVaultEntries,
                    accentColor: tokens.accent,
                    onSelectItem: { item in
                        viewModel.showOppositeVaultPicker = false
                        Task { await viewModel.moveAcrossVaults(items: [item], toPrivate: viewModel.isPrivateMode) }
                    },
                    onCancel: {
                        viewModel.showOppositeVaultPicker = false
                    }
                )
            }
    }

    private var sortAndOptionsMenu: some View {
        Menu {
            Section("Sort Files By") {
                ForEach(VaultSortOrder.allCases) { option in
                    Button {
                        viewModel.sortOrder = option
                    } label: {
                        if viewModel.sortOrder == option {
                            Label(option.rawValue, systemImage: "checkmark")
                        } else {
                            Text(option.rawValue)
                        }
                    }
                }
            }

            Divider()

            Button {
                viewModel.showPINSetupSheet = true
            } label: {
                Label(
                    viewModel.authService.hasConfiguredPIN ? "Change or Remove Vault PIN" : "Set Fallback Vault PIN",
                    systemImage: "key.fill"
                )
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down.circle")
        }
        .accessibilityLabel("Sort and Vault Options")
    }

    private var importMenuButton: some View {
        Menu {
            Button {
                viewModel.showPhotosPicker = true
            } label: {
                Label("Import from Photos & Videos", systemImage: "photo.on.rectangle.angled")
            }

            Button {
                viewModel.showFileImporter = true
            } label: {
                Label("Import from iOS Files", systemImage: "doc.badge.plus")
            }

            Button {
                Task { await viewModel.openOppositeVaultPicker() }
            } label: {
                Label(
                    viewModel.isPrivateMode ? "Move from Files Vault" : "Move from Private Vault",
                    systemImage: viewModel.isPrivateMode ? "lock.doc.fill" : "folder.fill"
                )
            }

            Divider()

            Button {
                viewModel.newFolderName = ""
                viewModel.showNewFolderAlert = true
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
        } label: {
            Image(systemName: "plus.circle.fill")
                .font(.title3)
        }
        .accessibilityLabel("Import or Create")
    }

    private func vaultContentList(tokens: PrismThemeTokens) -> some View {
        VStack(spacing: 0) {
            if !viewModel.breadcrumbSegments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Button("Vault") { viewModel.currentRelativePath = "" }
                            .font(.caption.weight(.semibold))
                        ForEach(Array(viewModel.breadcrumbSegments.enumerated()), id: \.offset) { idx, part in
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Button(part) {
                                viewModel.currentRelativePath = viewModel.breadcrumbSegments.prefix(idx + 1).joined(separator: "/")
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                }
            }

            if let progress = viewModel.archiveProgress {
                VStack(alignment: .leading, spacing: 4) {
                    Text(viewModel.archiveStatusMessage ?? "Processing…")
                        .font(.caption.weight(.medium))
                    ProgressView(value: progress)
                        .tint(tokens.accent)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }

            if let statusBanner = viewModel.statusBanner {
                Text(statusBanner)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tokens.accent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
            }

            if let errorBanner = viewModel.errorBanner {
                Text(errorBanner)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
            }

            List {
                Section {
                    if viewModel.filteredEntries.isEmpty {
                        VStack(spacing: 14) {
                            ContentUnavailableView(
                                viewModel.isPrivateMode ? "Private Vault is Empty" : "No Files Yet",
                                systemImage: viewModel.isPrivateMode ? "lock.doc" : "folder",
                                description: Text(viewModel.isPrivateMode
                                    ? "Import photos, videos, or files here to hide them from iOS Files and backups."
                                    : "Downloads, imported media, and saved .webarchive pages appear here and in the iOS Files app.")
                            )
                            HStack(spacing: 10) {
                                Button {
                                    viewModel.showPhotosPicker = true
                                } label: {
                                    Label("Import Photos", systemImage: "photo.on.rectangle")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(tokens.accent)

                                Button {
                                    viewModel.showFileImporter = true
                                } label: {
                                    Label("Import Files", systemImage: "doc.badge.plus")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                            }
                            .padding(.bottom, 8)
                        }
                        .prismGlassListRow()
                    } else {
                        ForEach(viewModel.filteredEntries) { item in
                            vaultRow(for: item, tokens: tokens)
                                .prismGlassListRow()
                        }
                    }
                } footer: {
                    if !viewModel.freeStorageLabel.isEmpty {
                        Text("\(viewModel.filteredEntries.count) item(s) • \(viewModel.freeStorageLabel) available on iPhone")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .refreshable {
                await viewModel.reloadDirectory()
            }

            if viewModel.isSelecting && !viewModel.selectedIDs.isEmpty {
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        Button {
                            let targets = viewModel.entries.filter { viewModel.selectedIDs.contains($0.id) }
                            Task { await viewModel.moveAcrossVaults(items: targets, toPrivate: !viewModel.isPrivateMode) }
                        } label: {
                            Label(
                                viewModel.isPrivateMode ? "To Files" : "To Private",
                                systemImage: viewModel.isPrivateMode ? "folder.fill" : "lock.shield.fill"
                            )
                            .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.glass)

                        Button {
                            Task { await viewModel.compressSelected() }
                        } label: {
                            Label("Zip (\(viewModel.selectedIDs.count))", systemImage: "archivebox.fill")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.glass)

                        Button(role: .destructive) {
                            viewModel.showDeleteSelectedConfirm = true
                        } label: {
                            Label("Delete", systemImage: "trash.fill")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.glass)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    @ViewBuilder
    private func vaultRow(for item: VaultEntryItem, tokens: PrismThemeTokens) -> some View {
        HStack(spacing: 12) {
            Button {
                handleRowTap(item)
            } label: {
                HStack(spacing: 12) {
                    if viewModel.isSelecting {
                        Image(systemName: viewModel.selectedIDs.contains(item.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(viewModel.selectedIDs.contains(item.id) ? tokens.accent : .secondary)
                    }

                    Image(systemName: VaultBrowserViewModel.iconName(for: item))
                        .font(.title3)
                        .foregroundStyle(item.isDirectory ? .blue : tokens.accent)
                        .frame(width: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        HStack(spacing: 8) {
                            if !item.isDirectory {
                                Text(ByteCountFormatter.string(fromByteCount: item.byteSize, countStyle: .file))
                            } else {
                                Text("Folder")
                            }
                            Text("•")
                            Text(item.modifiedAt, style: .date)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !viewModel.isSelecting && !item.isDirectory {
                ShareLink(item: item.url) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Share \(item.name)")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                Task { await viewModel.moveAcrossVaults(items: [item], toPrivate: !item.isPrivate) }
            } label: {
                Label(
                    item.isPrivate ? "Files Vault" : "Private Vault",
                    systemImage: item.isPrivate ? "folder.fill" : "lock.shield.fill"
                )
            }
            .tint(item.isPrivate ? .blue : .purple)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                viewModel.pendingDeleteItem = item
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .contextMenu {
            if item.kind == .audio || item.kind == .video {
                Button {
                    viewModel.audioCenter.playFile(at: item.url, title: item.name)
                } label: {
                    Label("Play Background Audio", systemImage: "headphones")
                }
            }

            if !item.isDirectory && item.url.pathExtension.lowercased() == "zip" {
                Button {
                    viewModel.pendingExtractItem = item
                } label: {
                    Label("Extract Here", systemImage: "archivebox.fill")
                }
            }

            Button {
                Task { await viewModel.moveAcrossVaults(items: [item], toPrivate: !item.isPrivate) }
            } label: {
                Label(
                    item.isPrivate ? "Move to Files Vault" : "Move to Private Vault",
                    systemImage: item.isPrivate ? "folder.fill" : "lock.shield.fill"
                )
            }

            if !item.isDirectory && (item.kind == .image || item.kind == .video) {
                Button {
                    Task { await viewModel.saveToPhotoLibrary(item) }
                } label: {
                    Label("Save to Photos", systemImage: "square.and.arrow.down")
                }
            }

            Button {
                viewModel.renameText = item.name
                viewModel.renamingItem = item
            } label: {
                Label("Rename", systemImage: "pencil")
            }

            Button {
                Task { await viewModel.prepareMoveSheet(for: item) }
            } label: {
                Label("Move to Folder", systemImage: "folder")
            }

            if !item.isDirectory {
                ShareLink(item: item.url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }

            Button(role: .destructive) {
                viewModel.pendingDeleteItem = item
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func handleRowTap(_ item: VaultEntryItem) {
        if viewModel.isSelecting {
            viewModel.toggleSelection(for: item)
        } else if item.isDirectory {
            viewModel.currentRelativePath = item.relativePath
        } else {
            openItem(item)
        }
    }

    private func openItem(_ item: VaultEntryItem) {
        switch item.kind {
        case .video:
            if let onPlayMediaFile {
                onPlayMediaFile(item.url, item.name)
            } else {
                viewModel.audioCenter.playFile(at: item.url, title: item.name)
            }
        case .audio:
            viewModel.audioCenter.playFile(at: item.url, title: item.name)
        case .archive where item.url.pathExtension.lowercased() == "zip":
            viewModel.pendingExtractItem = item
        default:
            if let onPlayMediaFile {
                onPlayMediaFile(item.url, item.name)
            }
        }
    }
}
