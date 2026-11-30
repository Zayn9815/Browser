import PrismCore
import SwiftUI
import UniformTypeIdentifiers

public struct ExtensionsManagerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable private var coordinator: ExtensionRuntimeCoordinator
    @Bindable private var activeTabGrants: ActiveTabGrantStore
    @State private var themeEngine = PrismThemeEngine.shared

    @State private var searchText = ""
    @State private var showArchiveImporter = false
    @State private var showFolderImporter = false
    @State private var importErrorMessage: String?

    private let activeTabID: UUID
    private let activePageURL: URL?
    private let isIncognito: Bool
    private let isDeveloperMode: Bool
    private let onSelectExtension: @MainActor (String) -> Void
    private let onOpenInstallReview: @MainActor (URL) -> Void
    private let onOpenPopup: @MainActor (String) -> Void

    public init(
        coordinator: ExtensionRuntimeCoordinator,
        activeTabGrants: ActiveTabGrantStore,
        activeTabID: UUID,
        activePageURL: URL?,
        isIncognito: Bool,
        isDeveloperMode: Bool,
        onSelectExtension: @escaping @MainActor (String) -> Void,
        onOpenInstallReview: @escaping @MainActor (URL) -> Void,
        onOpenPopup: @escaping @MainActor (String) -> Void
    ) {
        self.coordinator = coordinator
        self.activeTabGrants = activeTabGrants
        self.activeTabID = activeTabID
        self.activePageURL = activePageURL
        self.isIncognito = isIncognito
        self.isDeveloperMode = isDeveloperMode
        self.onSelectExtension = onSelectExtension
        self.onOpenInstallReview = onOpenInstallReview
        self.onOpenPopup = onOpenPopup
    }

    private var filteredExtensions: [InstalledExtension] {
        let all = coordinator.extensions
        guard !searchText.isEmpty else { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.summary.localizedCaseInsensitiveContains(searchText) ||
            $0.author.localizedCaseInsensitiveContains(searchText)
        }
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        NavigationStack {
            List {
                if let activePageURL,
                   let host = activePageURL.host,
                   !host.isEmpty {
                    activeSiteSection(host: host, url: activePageURL, tokens: tokens)
                }

                if filteredExtensions.isEmpty {
                    Section {
                        ContentUnavailableView(
                            searchText.isEmpty ? "No Extensions Installed" : "No Matching Extensions",
                            systemImage: "puzzlepiece.extension",
                            description: Text(
                                searchText.isEmpty
                                    ? "Install a .zip, .user.js, .crx, .prismext package, or unpacked folder from Files."
                                    : "Try a different search term."
                            )
                        )
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section("Installed Extensions (\(filteredExtensions.count))") {
                        ForEach(filteredExtensions) { ext in
                            extensionRow(ext, tokens: tokens)
                        }
                    }
                    .prismGlassListRow()
                }
            }
            .listStyle(.insetGrouped)
            .prismThemedScrollChrome()
            .searchable(text: $searchText, prompt: "Search extensions")
            .navigationTitle("Extensions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button {
                            showArchiveImporter = true
                        } label: {
                            Label("From File or ZIP (.zip, .crx, .prismext, .js)", systemImage: "doc.zipper")
                        }

                        Button {
                            showFolderImporter = true
                        } label: {
                            Label("From Unpacked Folder", systemImage: "folder")
                        }
                    } label: {
                        Label("Install", systemImage: "plus")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .background {
                Color.clear
                    .fileImporter(
                        isPresented: $showArchiveImporter,
                        allowedContentTypes: [.zip, .data, .javaScript, .plainText],
                        allowsMultipleSelection: false
                    ) { result in
                        handleImportResult(result)
                    }
                Color.clear
                    .fileImporter(
                        isPresented: $showFolderImporter,
                        allowedContentTypes: [.folder],
                        allowsMultipleSelection: false
                    ) { result in
                        handleImportResult(result)
                    }
            }
            .alert(
                "Import Error",
                isPresented: Binding(
                    get: { importErrorMessage != nil },
                    set: { if !$0 { importErrorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importErrorMessage ?? "")
            }
        }
        .prismThemedSheetChrome()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func activeSiteSection(host: String, url: URL, tokens: PrismThemeTokens) -> some View {
        let onClickCandidates = coordinator.extensions.filter {
            $0.isEnabled && $0.hostAccessMode == .onClick &&
            ExtensionInjectionGate.isAllowed(url: url, isIncognito: isIncognito, allowInIncognito: $0.allowInIncognito)
        }
        if !onClickCandidates.isEmpty {
            Section("On-Click Access for \(host)") {
                ForEach(onClickCandidates) { ext in
                    let granted = activeTabGrants.hasGrant(extensionID: ext.id, tabID: activeTabID, url: url)
                    HStack(spacing: 12) {
                        Image(systemName: "puzzlepiece.extension.fill")
                            .foregroundStyle(granted ? tokens.accent : tokens.secondaryText)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ext.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(tokens.primaryText)
                            Text(granted ? "Granted for this tab & origin" : "Tap Allow Once to run on \(host)")
                                .font(.caption)
                                .foregroundStyle(tokens.secondaryText)
                        }
                        Spacer()
                        Button(granted ? "Granted" : "Allow Once") {
                            activeTabGrants.grant(extensionID: ext.id, tabID: activeTabID, url: url)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(granted ? .green : tokens.accent)
                        .controlSize(.small)
                        .disabled(granted)
                    }
                }
            }
            .prismGlassListRow()
        }
    }

    private func extensionRow(_ ext: InstalledExtension, tokens: PrismThemeTokens) -> some View {
        HStack(spacing: 12) {
            Button {
                onSelectExtension(ext.id)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: ext.isUnpackedDev ? "hammer.fill" : "puzzlepiece.extension.fill")
                        .font(.title3)
                        .foregroundStyle(ext.isEnabled ? tokens.accent : tokens.secondaryText)
                        .frame(width: 36, height: 36)
                        .prismGlassCard(cornerRadius: 10)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(ext.name)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(tokens.primaryText)
                                .lineLimit(1)
                            if ext.isUnpackedDev && isDeveloperMode {
                                Text("DEV")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(tokens.accentText)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(tokens.accent, in: Capsule())
                            }
                        }
                        Text("v\(ext.version) • \(ext.hostAccessMode.displayName)")
                            .font(.caption)
                            .foregroundStyle(tokens.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if ext.hasPopup && ext.isEnabled {
                Button {
                    onOpenPopup(ext.id)
                } label: {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tokens.accent)
                        .padding(6)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Open \(ext.name) Popup")
            }

            Toggle("", isOn: Binding(
                get: { ext.isEnabled },
                set: { coordinator.setEnabled($0, for: ext.id) }
            ))
            .labelsHidden()
        }
    }

    private func handleImportResult(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            if let url = urls.first {
                onOpenInstallReview(url)
            }
        case .failure(let error):
            importErrorMessage = error.localizedDescription
        }
    }
}
