import ExtensionEngine
import PrismCore
import SwiftData
import SwiftUI
import VaultManager

public struct ShieldAndSiteMenuSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable private var store: BrowserStore
    @State private var themeEngine = PrismThemeEngine.shared

    public init(store: BrowserStore) {
        self.store = store
    }

    private var hasLoadedPage: Bool {
        store.activeTab.currentURL != nil
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        ZStack {
            PrismThemeBackdropView()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    headerRow(tokens: tokens)
                    connectionAndShieldSection(tokens: tokens)
                    siteAppearanceSection(tokens: tokens)
                    extensionsOnSiteSection(tokens: tokens)
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 28)
            }
        }
        .prismThemedSheetChrome()
        .presentationDetents([.large, .medium])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Header

    private func headerRow(tokens: PrismThemeTokens) -> some View {
        ZStack {
            Text("Shield & Site Controls")
                .font(.headline.weight(.bold))
                .foregroundStyle(tokens.primaryText)

            HStack {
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

    // MARK: - Connection & Privacy Shield

    private func connectionAndShieldSection(tokens: PrismThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "Connection & Privacy Shield", tokens: tokens)

            VStack(spacing: 0) {
                connectionStatusRow(tokens: tokens)

                rowDivider(tokens: tokens)

                HStack(spacing: 12) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(tokens.accent)
                        .frame(width: 28, alignment: .center)

                    Text(hasLoadedPage ? "Trackers & Ads Blocked" : "Session Trackers Blocked")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tokens.primaryText)

                    Spacer()

                    let blockedCount = hasLoadedPage
                        ? store.activeTab.blockedTrackerCount
                        : store.trackerMonitor.sessionTotalBlocked

                    Text("\(blockedCount)")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(tokens.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(tokens.accent.opacity(0.16), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(tokens.glowAccent.opacity(0.45), lineWidth: 0.8)
                        )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 54)

                rowDivider(tokens: tokens)

                HStack(spacing: 12) {
                    Image(systemName: "hand.raised.shield.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(tokens.accent)
                        .frame(width: 28, alignment: .center)

                    Toggle(
                        hasLoadedPage ? "Block Ads & Trackers on This Site" : "Global Ad & Tracker Shield",
                        isOn: Binding(
                            get: { hasLoadedPage ? store.isActiveSiteAdBlockEnabled : store.globalAdBlockEnabled },
                            set: { _ in store.toggleActiveSiteAdBlock() }
                        )
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tokens.primaryText)
                    .tint(tokens.accent)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(minHeight: 54)
            }
            .padding(.vertical, 4)
            .prismGlassCard(cornerRadius: 24, bottomGlow: true)
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(tokens.cardRimGlow, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }
    }

    private func connectionStatusRow(tokens: PrismThemeTokens) -> some View {
        let iconName: String
        let iconColor: Color
        let title: String
        let subtitle: String
        let badgeText: String

        if hasLoadedPage {
            let secure = store.activeTab.hasOnlySecureContent
            iconName = secure ? "lock.shield.fill" : "exclamationmark.triangle.fill"
            iconColor = secure ? tokens.success : tokens.warning
            title = store.activeTab.displayHost
            subtitle = secure
                ? "TLS Encrypted Connection (HTTPS)"
                : "Unencrypted or Mixed Content"
            badgeText = secure ? "HTTPS" : "Mixed"
        } else if store.activeTab.isIncognito {
            iconName = "lock.shield.fill"
            iconColor = tokens.incognitoAccent
            title = "Private Start Page"
            subtitle = "Ephemeral session — zero cookies or history saved"
            badgeText = "Private"
        } else {
            iconName = "shield.lefthalf.filled"
            iconColor = tokens.accent
            title = "PrismDM Start Page"
            subtitle = "Local Start Page — Shield ready for your next site"
            badgeText = "Ready"
        }

        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(tokens.elevatedSurface.opacity(tokens.isLight ? 0.92 : 0.85))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(iconColor.opacity(0.42), lineWidth: 1)
                    )
                    .shadow(color: iconColor.opacity(tokens.isLight ? 0.14 : 0.30), radius: 6)

                Image(systemName: iconName)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(iconColor)
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tokens.primaryText)
                    .lineLimit(1)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(tokens.secondaryText)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            statusPill(text: badgeText, color: iconColor)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Site Appearance

    private func siteAppearanceSection(tokens: PrismThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "Site Appearance", tokens: tokens)

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "textformat.size")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(tokens.accent)
                        .frame(width: 28, alignment: .center)

                    Text("Page Zoom")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tokens.primaryText)

                    Spacer()

                    HStack(spacing: 8) {
                        zoomStepButton(
                            systemImage: "minus",
                            isDisabled: store.settings.defaultPageZoom <= 0.76,
                            tokens: tokens
                        ) {
                            store.setDefaultPageZoom(max(0.75, store.settings.defaultPageZoom - 0.05))
                        }

                        Text("\(Int((store.settings.defaultPageZoom * 100).rounded()))%")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(tokens.primaryText)
                            .frame(minWidth: 42)

                        zoomStepButton(
                            systemImage: "plus",
                            isDisabled: store.settings.defaultPageZoom >= 1.49,
                            tokens: tokens
                        ) {
                            store.setDefaultPageZoom(min(1.50, store.settings.defaultPageZoom + 0.05))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(minHeight: 54)

                rowDivider(tokens: tokens)

                HStack(spacing: 12) {
                    Image(systemName: "moon.stars.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(tokens.accent)
                        .frame(width: 28, alignment: .center)

                    Toggle(
                        "Dark Mode on This Site",
                        isOn: Binding(
                            get: { store.isActiveTabDarkModeEnabled },
                            set: { _ in store.toggleActiveSiteDarkMode() }
                        )
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tokens.primaryText)
                    .tint(tokens.accent)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(minHeight: 54)
                .disabled(!hasLoadedPage)
                .opacity(hasLoadedPage ? 1.0 : 0.45)

                rowDivider(tokens: tokens)

                HStack(spacing: 12) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(tokens.accent)
                        .frame(width: 28, alignment: .center)

                    Toggle(
                        "Request Desktop Site",
                        isOn: Binding(
                            get: { store.activeTab.preferDesktopUserAgent },
                            set: { _ in store.toggleActiveTabDesktopUserAgent() }
                        )
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tokens.primaryText)
                    .tint(tokens.accent)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(minHeight: 54)
                .disabled(!hasLoadedPage)
                .opacity(hasLoadedPage ? 1.0 : 0.45)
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

    private func zoomStepButton(
        systemImage: String,
        isDisabled: Bool,
        tokens: PrismThemeTokens,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.caption.weight(.bold))
                .foregroundStyle(tokens.primaryText)
                .frame(width: 30, height: 28)
                .background(tokens.elevatedSurface.opacity(0.85), in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(tokens.glassStroke, lineWidth: 0.9)
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.4 : 1.0)
    }

    // MARK: - Extensions on This Site

    private enum SiteExtensionStatus {
        case active
        case ask
        case blocked(String)
    }

    private func siteStatus(for ext: InstalledExtension) -> SiteExtensionStatus {
        guard ext.isEnabled else {
            return .blocked("Disabled")
        }
        guard let url = store.activeTab.currentURL else {
            return .blocked("Start Page")
        }
        let gateDecision = ExtensionInjectionGate.evaluate(
            url: url,
            isIncognito: store.activeTab.isIncognito,
            allowInIncognito: ext.allowInIncognito
        )
        switch gateDecision {
        case .blocked(let reason):
            switch reason {
            case .incognitoNotAllowed:
                return .blocked("Private Blocked")
            case .protectedAuthHost, .googleSignInSheet:
                return .blocked("Protected")
            default:
                return .blocked("Blocked")
            }
        case .allowed:
            break
        }

        let hasGrant = store.activeTabGrants.hasGrant(
            extensionID: ext.id,
            tabID: store.activeTabID,
            url: url
        )
        let perm = HostPermissionEvaluator.evaluate(
            url: url,
            hostAccessMode: ext.hostAccessMode,
            matchPatterns: ext.matchPatterns,
            excludePatterns: ext.excludePatterns,
            activeTabGranted: hasGrant
        )
        switch perm {
        case .allowed:
            return .active
        case .needsClickGrant:
            return .ask
        case .denied:
            return .blocked("Blocked")
        }
    }

    private func extensionsOnSiteSection(tokens: PrismThemeTokens) -> some View {
        let extensions = store.extensionCoordinator.extensions

        return VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "Extensions on This Site", tokens: tokens)

            VStack(spacing: 0) {
                if extensions.isEmpty {
                    HStack(spacing: 12) {
                        Image(systemName: "puzzlepiece.extension")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(tokens.secondaryText)
                            .frame(width: 28, alignment: .center)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("No Extensions Installed")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(tokens.primaryText)
                            Text("Install WebExtensions, userscripts, or userstyles")
                                .font(.caption)
                                .foregroundStyle(tokens.secondaryText)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                } else {
                    ForEach(extensions) { ext in
                        extensionSiteRow(ext, tokens: tokens)
                        rowDivider(tokens: tokens)
                    }
                }

                Button {
                    store.presentSheet(.extensionsManager)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "puzzlepiece.extension.fill")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(tokens.accent)
                            .frame(width: 28, alignment: .center)

                        Text("Manage Extensions")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tokens.primaryText)

                        Spacer()

                        Text("\(store.activeExtensionCount) active")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(tokens.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(tokens.accent.opacity(0.16), in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(tokens.accent.opacity(0.40), lineWidth: 0.75)
                            )

                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(tokens.tertiaryText)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(minHeight: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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

    private func extensionSiteRow(_ ext: InstalledExtension, tokens: PrismThemeTokens) -> some View {
        let status = siteStatus(for: ext)

        return HStack(spacing: 12) {
            Image(systemName: ext.isUnpackedDev ? "hammer.fill" : "puzzlepiece.extension.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(ext.isEnabled ? tokens.accent : tokens.secondaryText)
                .frame(width: 28, alignment: .center)

            VStack(alignment: .leading, spacing: 2) {
                Text(ext.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tokens.primaryText)
                    .lineLimit(1)

                Text(ext.hostAccessMode.displayName)
                    .font(.caption)
                    .foregroundStyle(tokens.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            switch status {
            case .active:
                statusPill(text: "Active", color: tokens.success)

            case .ask:
                Button {
                    if let url = store.activeTab.currentURL {
                        store.activeTabGrants.grant(
                            extensionID: ext.id,
                            tabID: store.activeTabID,
                            url: url
                        )
                    }
                } label: {
                    statusPill(text: "Ask · Allow", color: tokens.warning)
                }
                .buttonStyle(.plain)

            case .blocked(let label):
                statusPill(text: label, color: tokens.destructive)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 52)
    }

    // MARK: - Helpers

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

    private func statusPill(text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.16), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(color.opacity(0.45), lineWidth: 0.8)
            )
    }

    private func rowDivider(tokens: PrismThemeTokens) -> some View {
        Rectangle()
            .fill(tokens.hairline)
            .frame(height: 0.6)
            .padding(.horizontal, 16)
    }
}

public struct BookmarksAndHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \BookmarkRecord.createdAt, order: .reverse) private var bookmarks: [BookmarkRecord]
    @Query(sort: \HistoryRecord.visitedAt, order: .reverse) private var history: [HistoryRecord]

    @State private var selectedSection = 0
    @State private var searchText = ""
    @State private var showClearHistoryConfirm = false

    private let onSelectURL: @MainActor (URL) -> Void

    public init(onSelectURL: @escaping @MainActor (URL) -> Void) {
        self.onSelectURL = onSelectURL
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Library", selection: $selectedSection) {
                    Text("Bookmarks").tag(0)
                    Text("History").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                List {
                    if selectedSection == 0 {
                        let filtered = searchText.isEmpty
                            ? bookmarks
                            : bookmarks.filter {
                                $0.title.localizedCaseInsensitiveContains(searchText) ||
                                $0.urlString.localizedCaseInsensitiveContains(searchText)
                            }
                        if filtered.isEmpty {
                            if searchText.isEmpty {
                                ContentUnavailableView("No Bookmarks", systemImage: "bookmark")
                                    .listRowBackground(Color.clear)
                            } else {
                                ContentUnavailableView.search(text: searchText)
                                    .listRowBackground(Color.clear)
                            }
                        } else {
                            Section {
                                ForEach(filtered) { item in
                                    Button {
                                        if let url = URL(string: item.urlString) {
                                            onSelectURL(url)
                                            dismiss()
                                        }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title)
                                                .font(.body.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text(item.urlString)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .onDelete { offsets in
                                    for idx in offsets {
                                        modelContext.delete(filtered[idx])
                                    }
                                    try? modelContext.save()
                                }
                            }
                            .prismGlassListRow()
                        }
                    } else {
                        let filtered = searchText.isEmpty
                            ? history
                            : history.filter {
                                $0.title.localizedCaseInsensitiveContains(searchText) ||
                                $0.urlString.localizedCaseInsensitiveContains(searchText)
                            }
                        if filtered.isEmpty {
                            if searchText.isEmpty {
                                ContentUnavailableView("No Browsing History", systemImage: "clock")
                                    .listRowBackground(Color.clear)
                            } else {
                                ContentUnavailableView.search(text: searchText)
                                    .listRowBackground(Color.clear)
                            }
                        } else {
                            Section {
                                ForEach(filtered) { item in
                                    Button {
                                        if let url = URL(string: item.urlString) {
                                            onSelectURL(url)
                                            dismiss()
                                        }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title)
                                                .font(.body.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            HStack {
                                                Text(item.host)
                                                Spacer()
                                                Text(item.visitedAt, style: .relative)
                                            }
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .onDelete { offsets in
                                    for idx in offsets {
                                        modelContext.delete(filtered[idx])
                                    }
                                    try? modelContext.save()
                                }
                            }
                            .prismGlassListRow()
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            .background(PrismThemeBackdropView())
            .toolbarBackground(.hidden, for: .navigationBar)
            .searchable(text: $searchText, prompt: "Filter bookmarks or history")
            .navigationTitle(selectedSection == 0 ? "Bookmarks" : "History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if selectedSection == 1 && !history.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Clear", role: .destructive) {
                            showClearHistoryConfirm = true
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .confirmationDialog(
                "Clear all browsing history?",
                isPresented: $showClearHistoryConfirm,
                titleVisibility: .visible
            ) {
                Button("Clear All History", role: .destructive) {
                    for entry in history {
                        modelContext.delete(entry)
                    }
                    try? modelContext.save()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .prismThemedSheetChrome()
    }
}
