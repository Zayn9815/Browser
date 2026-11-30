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
    @State private var developerModeActive: Bool
    @State private var reloadingExtensionIDs: Set<String> = []
    @State private var recentlyReloadedIDs: Set<String> = []
    @State private var isReloadingAll = false

    private let activeTabID: UUID
    private let activePageURL: URL?
    private let isIncognito: Bool
    private let isDeveloperMode: Bool
    private let onSelectExtension: @MainActor (String) -> Void
    private let onOpenInstallReview: @MainActor (URL) -> Void
    private let onOpenPopup: @MainActor (String) -> Void
    private let onToggleDeveloperMode: (@MainActor (Bool) -> Void)?

    public init(
        coordinator: ExtensionRuntimeCoordinator,
        activeTabGrants: ActiveTabGrantStore,
        activeTabID: UUID,
        activePageURL: URL?,
        isIncognito: Bool,
        isDeveloperMode: Bool,
        onSelectExtension: @escaping @MainActor (String) -> Void,
        onOpenInstallReview: @escaping @MainActor (URL) -> Void,
        onOpenPopup: @escaping @MainActor (String) -> Void,
        onToggleDeveloperMode: (@MainActor (Bool) -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.activeTabGrants = activeTabGrants
        self.activeTabID = activeTabID
        self.activePageURL = activePageURL
        self.isIncognito = isIncognito
        self.isDeveloperMode = isDeveloperMode
        self._developerModeActive = State(initialValue: isDeveloperMode)
        self.onSelectExtension = onSelectExtension
        self.onOpenInstallReview = onOpenInstallReview
        self.onOpenPopup = onOpenPopup
        self.onToggleDeveloperMode = onToggleDeveloperMode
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

    private var enabledCount: Int {
        coordinator.extensions.filter(\.isEnabled).count
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        ZStack {
            PrismThemeBackdropView()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    headerRow(tokens: tokens)
                    searchAndDeveloperBar(tokens: tokens)

                    if let activePageURL,
                       let host = activePageURL.host,
                       !host.isEmpty {
                        activeSiteSection(host: host, url: activePageURL, tokens: tokens)
                    }

                    installedExtensionsSection(tokens: tokens)
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 28)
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
        .onChange(of: isDeveloperMode) { _, newValue in
            developerModeActive = newValue
        }
        .prismThemedSheetChrome()
        .presentationDetents([.large, .medium])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Header Row

    private func headerRow(tokens: PrismThemeTokens) -> some View {
        ZStack {
            Text("Extensions")
                .font(.title3.weight(.bold))
                .foregroundStyle(tokens.primaryText)

            HStack {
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
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.caption.weight(.bold))
                        Text("Install")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(tokens.accentText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(
                        Capsule()
                            .fill(tokens.accent)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(tokens.glowAccent.opacity(0.85), lineWidth: 1.1)
                    )
                    .shadow(
                        color: tokens.glowAccent.opacity(tokens.isLight ? 0.22 : 0.48),
                        radius: 9,
                        y: 2
                    )
                }

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Text("Done")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tokens.primaryText)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(tokens.cardSurface))
                        .overlay(
                            Capsule()
                                .strokeBorder(tokens.glowAccent.opacity(0.88), lineWidth: 1.3)
                        )
                        .shadow(
                            color: tokens.glowAccent.opacity(tokens.isLight ? 0.22 : 0.44),
                            radius: 9,
                            y: 2
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 4)
    }

    // MARK: - Search & Developer Mode Pill Bar

    private func searchAndDeveloperBar(tokens: PrismThemeTokens) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tokens.accent)

                TextField("Search extensions", text: $searchText)
                    .font(.subheadline)
                    .foregroundStyle(tokens.primaryText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(tokens.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Capsule().fill(tokens.cardSurface))
            .overlay(
                Capsule()
                    .strokeBorder(tokens.cardRimGlow, lineWidth: 1)
            )

            HStack(spacing: 10) {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        developerModeActive.toggle()
                    }
                    onToggleDeveloperMode?(developerModeActive)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "hammer.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(developerModeActive ? tokens.accent : tokens.secondaryText)

                        Text("Developer Mode")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(tokens.primaryText)

                        Text(developerModeActive ? "ON" : "OFF")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(developerModeActive ? tokens.accentText : tokens.secondaryText)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(developerModeActive ? tokens.accent : tokens.elevatedSurface)
                            )
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(tokens.cardSurface))
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                developerModeActive ? tokens.glowAccent.opacity(0.85) : tokens.glassStroke,
                                lineWidth: developerModeActive ? 1.2 : 0.9
                            )
                    )
                    .shadow(
                        color: developerModeActive
                            ? tokens.glowAccent.opacity(tokens.isLight ? 0.18 : 0.36)
                            : .clear,
                        radius: 8,
                        y: 1
                    )
                }
                .buttonStyle(.plain)

                Spacer()

                if !coordinator.extensions.isEmpty {
                    Button {
                        reloadAllExtensions()
                    } label: {
                        HStack(spacing: 5) {
                            if isReloadingAll {
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(tokens.accent)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.caption.weight(.bold))
                            }
                            Text("Reload")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(tokens.accent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(tokens.cardSurface))
                        .overlay(
                            Capsule()
                                .strokeBorder(tokens.accent.opacity(0.45), lineWidth: 0.9)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isReloadingAll)
                }
            }
        }
    }

    // MARK: - On-Click Active Site Section

    @ViewBuilder
    private func activeSiteSection(host: String, url: URL, tokens: PrismThemeTokens) -> some View {
        let onClickCandidates = coordinator.extensions.filter {
            $0.isEnabled && $0.hostAccessMode == .onClick &&
            ExtensionInjectionGate.isAllowed(url: url, isIncognito: isIncognito, allowInIncognito: $0.allowInIncognito)
        }
        if !onClickCandidates.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(title: "On-Click Access for \(host)", tokens: tokens)

                VStack(spacing: 0) {
                    ForEach(Array(onClickCandidates.enumerated()), id: \.element.id) { index, ext in
                        let granted = activeTabGrants.hasGrant(extensionID: ext.id, tabID: activeTabID, url: url)
                        HStack(spacing: 12) {
                            Image(systemName: "puzzlepiece.extension.fill")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(granted ? tokens.success : tokens.accent)
                                .frame(width: 28, alignment: .center)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(ext.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(tokens.primaryText)
                                    .lineLimit(1)
                                Text(granted ? "Granted for this tab & origin" : "Tap Allow Once to run on \(host)")
                                    .font(.caption)
                                    .foregroundStyle(tokens.secondaryText)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 8)

                            Button {
                                activeTabGrants.grant(extensionID: ext.id, tabID: activeTabID, url: url)
                            } label: {
                                Text(granted ? "Granted" : "Allow Once")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(granted ? tokens.success : tokens.accentText)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule()
                                            .fill(granted ? tokens.success.opacity(0.16) : tokens.accent)
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(
                                                granted ? tokens.success.opacity(0.50) : tokens.glowAccent.opacity(0.8),
                                                lineWidth: 0.9
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(granted)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)

                        if index < onClickCandidates.count - 1 {
                            Rectangle()
                                .fill(tokens.hairline)
                                .frame(height: 0.6)
                                .padding(.horizontal, 16)
                        }
                    }
                }
                .padding(.vertical, 4)
                .prismGlassCard(cornerRadius: 24)
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(tokens.cardRimGlow, lineWidth: 1)
                        .allowsHitTesting(false)
                )
            }
        }
    }

    // MARK: - Installed Extensions Section

    private func installedExtensionsSection(tokens: PrismThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionHeader(title: "Installed Extensions", tokens: tokens)
                Spacer()
                Text("\(enabledCount) active · \(filteredExtensions.count) total")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(tokens.secondaryText)
            }

            if filteredExtensions.isEmpty {
                VStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(tokens.elevatedSurface.opacity(0.88))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(tokens.cardRimGlow, lineWidth: 1)
                            )
                            .shadow(
                                color: tokens.glowAccent.opacity(tokens.isLight ? 0.14 : 0.30),
                                radius: 10
                            )

                        Image(systemName: "puzzlepiece.extension")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(tokens.accent)
                    }
                    .frame(width: 60, height: 60)

                    Text(searchText.isEmpty ? "No Extensions Installed" : "No Matching Extensions")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(tokens.primaryText)

                    Text(
                        searchText.isEmpty
                            ? "Install a .zip, .user.js, .crx, .prismext package, or unpacked folder from Files."
                            : "Try a different search term."
                    )
                    .font(.caption)
                    .foregroundStyle(tokens.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)

                    if searchText.isEmpty {
                        Button {
                            showArchiveImporter = true
                        } label: {
                            Label("Install from Files", systemImage: "plus.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(tokens.accentText)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .background(Capsule().fill(tokens.accent))
                                .shadow(
                                    color: tokens.glowAccent.opacity(tokens.isLight ? 0.22 : 0.42),
                                    radius: 8
                                )
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .padding(.horizontal, 16)
                .prismGlassCard(cornerRadius: 24, bottomGlow: true)
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(tokens.cardRimGlow, lineWidth: 1)
                        .allowsHitTesting(false)
                )
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(filteredExtensions) { ext in
                        extensionCard(ext, tokens: tokens)
                    }
                }
            }
        }
    }

    private func extensionCard(_ ext: InstalledExtension, tokens: PrismThemeTokens) -> some View {
        let isReloading = reloadingExtensionIDs.contains(ext.id)
        let justReloaded = recentlyReloadedIDs.contains(ext.id)
        let iconTint = ext.isEnabled ? tokens.accent : tokens.secondaryText
        let statusText: String = isReloading
            ? "Reloading…"
            : (justReloaded ? "Reloaded" : (ext.isEnabled ? "Active" : "Paused"))
        let statusColor: Color = isReloading
            ? tokens.warning
            : (ext.isEnabled ? tokens.success : tokens.secondaryText)

        return HStack(spacing: 12) {
            Button {
                onSelectExtension(ext.id)
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(tokens.elevatedSurface.opacity(tokens.isLight ? 0.92 : 0.86))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        ext.isEnabled ? tokens.glowAccent.opacity(0.45) : tokens.glassStroke,
                                        lineWidth: 1
                                    )
                            )
                            .shadow(
                                color: ext.isEnabled
                                    ? tokens.glowAccent.opacity(tokens.isLight ? 0.14 : 0.28)
                                    : .clear,
                                radius: 7
                            )

                        Image(systemName: ext.isUnpackedDev ? "hammer.fill" : "puzzlepiece.extension.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(iconTint)
                    }
                    .frame(width: 46, height: 46)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(ext.name)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(tokens.primaryText)
                                .lineLimit(1)

                            if ext.isUnpackedDev && developerModeActive {
                                Text("DEV")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(tokens.accentText)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(tokens.accent, in: Capsule())
                            }
                        }

                        HStack(spacing: 6) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(statusColor)
                                    .frame(width: 6, height: 6)
                                Text(statusText)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(statusColor)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(statusColor.opacity(0.14), in: Capsule())

                            Text("v\(ext.version) • \(ext.hostAccessMode.displayName)")
                                .font(.caption)
                                .foregroundStyle(tokens.secondaryText)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                if ext.hasPopup && ext.isEnabled {
                    Button {
                        onOpenPopup(ext.id)
                    } label: {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tokens.accent)
                            .frame(width: 32, height: 32)
                            .background(tokens.elevatedSurface.opacity(0.85), in: Circle())
                            .overlay(
                                Circle()
                                    .strokeBorder(tokens.accent.opacity(0.40), lineWidth: 0.9)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open \(ext.name) Popup")
                }

                if developerModeActive || ext.isUnpackedDev {
                    Button {
                        reloadExtension(ext.id)
                    } label: {
                        Group {
                            if isReloading {
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(tokens.accent)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(tokens.accent)
                            }
                        }
                        .frame(width: 32, height: 32)
                        .background(tokens.elevatedSurface.opacity(0.85), in: Circle())
                        .overlay(
                            Circle()
                                .strokeBorder(tokens.accent.opacity(0.40), lineWidth: 0.9)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isReloading)
                    .accessibilityLabel("Reload \(ext.name)")
                }

                Toggle(
                    "",
                    isOn: Binding(
                        get: { ext.isEnabled },
                        set: { newValue in
                            withAnimation(.easeInOut(duration: 0.18)) {
                                recentlyReloadedIDs.remove(ext.id)
                                coordinator.setEnabled(newValue, for: ext.id)
                            }
                        }
                    )
                )
                .labelsHidden()
                .tint(tokens.accent)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .prismGlassCard(cornerRadius: 22)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    ext.isEnabled ? tokens.cardRimGlow : tokens.glassStroke.opacity(0.45),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
        )
    }

    // MARK: - Helpers & Actions

    private func sectionHeader(title: String, tokens: PrismThemeTokens) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(tokens.accent)
                .frame(width: 3, height: 18)
                .shadow(
                    color: tokens.glowAccent.opacity(tokens.isLight ? 0.25 : 0.65),
                    radius: 5
                )

            Text(title)
                .font(.headline.weight(.bold))
                .foregroundStyle(tokens.primaryText)
        }
        .padding(.horizontal, 4)
    }

    private func reloadExtension(_ extensionID: String) {
        guard !reloadingExtensionIDs.contains(extensionID) else { return }
        reloadingExtensionIDs.insert(extensionID)
        Task { @MainActor in
            await coordinator.syncUnpackedExtensions()
            reloadingExtensionIDs.remove(extensionID)
            recentlyReloadedIDs.insert(extensionID)
            try? await Task.sleep(for: .seconds(2))
            recentlyReloadedIDs.remove(extensionID)
        }
    }

    private func reloadAllExtensions() {
        guard !isReloadingAll else { return }
        isReloadingAll = true
        let ids = coordinator.extensions.map(\.id)
        reloadingExtensionIDs.formUnion(ids)
        Task { @MainActor in
            await coordinator.syncUnpackedExtensions()
            reloadingExtensionIDs.subtract(ids)
            recentlyReloadedIDs.formUnion(ids)
            isReloadingAll = false
            try? await Task.sleep(for: .seconds(2))
            recentlyReloadedIDs.subtract(ids)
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
