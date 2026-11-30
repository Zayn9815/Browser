import AdBlockEngine
import PrismCore
import SwiftData
import SwiftUI
import VaultManager

public struct StartPageView: View {
    @Bindable private var store: BrowserStore
    @State private var themeEngine = PrismThemeEngine.shared
    private let bookmarks: [BookmarkRecord]
    private let onOpenDownloads: () -> Void
    private let onOpenVault: () -> Void
    private let onOpenSettings: (() -> Void)?

    @State private var isEditingShortcuts = false
    @State private var showAddShortcutSheet = false
    @State private var editingShortcut: StartPageShortcut?
    @State private var draftTitle = ""
    @State private var draftURL = ""
    @State private var showResetShortcutsConfirm = false
    @State private var dropTargetShortcutID: UUID?

    private let shortcutColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    public init(
        store: BrowserStore,
        bookmarks: [BookmarkRecord],
        onOpenDownloads: @escaping () -> Void,
        onOpenVault: @escaping () -> Void,
        onOpenSettings: (() -> Void)? = nil
    ) {
        self.store = store
        self.bookmarks = bookmarks
        self.onOpenDownloads = onOpenDownloads
        self.onOpenVault = onOpenVault
        self.onOpenSettings = onOpenSettings
    }

    private var isTopBarMode: Bool {
        store.settings.searchBarPosition == .top
    }

    private var offlineRuleCountText: String {
        let activeCount = store.adBlockCompiler.totalActiveRules
        if activeCount > 0 {
            return "\(activeCount) offline rules."
        }
        if let bundledCount = AdBlockManifestLoader.loadBundledManifest()?.totalRuleCount, bundledCount > 0 {
            return "\(bundledCount) offline rules."
        }
        return AdBlockManifestLoader.summary()
    }

    private var privacyRingProgress: Double {
        if store.activeTab.isIncognito {
            return 0.85
        }
        guard store.globalAdBlockEnabled else {
            return 0.12
        }
        let blocked = Double(store.trackerMonitor.sessionTotalBlocked)
        // Always show a vibrant active arc (0.68..0.94) that grows smoothly with blocked trackers
        let scaled = min(0.26, log10(max(1.0, blocked + 1.0)) * 0.11)
        return 0.68 + scaled
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        ZStack {
            PrismAtmosphericWallpaperView(themeEngine: themeEngine)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    headerSection(tokens: tokens)
                    favoritesCardSection(tokens: tokens)
                    privacyReportCard(tokens: tokens)
                    quickActionsSection(tokens: tokens)
                    if !bookmarks.isEmpty {
                        bookmarksSection(tokens: tokens)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, isTopBarMode ? 14 : 12)
                .padding(.bottom, 22)
            }
            .scrollIndicators(.hidden)
        }
        .sheet(isPresented: $showAddShortcutSheet) {
            shortcutEditorSheet(isEditingExisting: false)
                .prismThemedSheetChrome()
        }
        .sheet(item: $editingShortcut) { item in
            shortcutEditorSheet(isEditingExisting: true, existingID: item.id)
                .prismThemedSheetChrome()
        }
    }

    // MARK: - Top Brand Header & Glowing Sign In Pill

    private func headerSection(tokens: PrismThemeTokens) -> some View {
        let isIncognito = store.activeTab.isIncognito
        return HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 11) {
                if isIncognito {
                    ZStack {
                        Circle()
                            .fill(tokens.incognitoAccent.opacity(tokens.isLight ? 0.16 : 0.22))
                            .frame(width: 40, height: 40)
                        Image(systemName: "eye.slash.fill")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(tokens.incognitoAccent)
                    }
                    .overlay(
                        Circle()
                            .strokeBorder(tokens.incognitoAccent.opacity(0.65), lineWidth: 1.2)
                    )
                    .shadow(color: tokens.incognitoAccent.opacity(0.45), radius: 8)
                } else {
                    PrismLogoEmblemView(size: 40)
                }

                VStack(alignment: .leading, spacing: 1) {
                    if isIncognito {
                        (
                            Text("Prism")
                                .foregroundStyle(tokens.primaryText)
                            + Text("Private")
                                .foregroundStyle(tokens.incognitoAccent)
                        )
                        .font(.title.weight(.bold))
                        .lineLimit(1)

                        Text("Zero Cookies. Stay Private.")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tokens.secondaryText)
                            .lineLimit(1)
                    } else {
                        (
                            Text("Prism")
                                .foregroundStyle(tokens.primaryText)
                            + Text("DM")
                                .foregroundStyle(tokens.accent)
                        )
                        .font(.title.weight(.bold))
                        .lineLimit(1)

                        Text("Browse Fast. Stay Private.")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tokens.secondaryText)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 8)

            if !isIncognito {
                Button {
                    store.presentGoogleSignIn(manageAccount: store.googleAccount.isSignedIn)
                } label: {
                    Group {
                        if store.googleAccount.isSignedIn, let profile = store.googleAccount.profile {
                            HStack(spacing: 7) {
                                Text(profile.initials)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(tokens.accentText)
                                    .frame(width: 26, height: 26)
                                    .background(tokens.accent, in: Circle())
                                Text("Google")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(tokens.primaryText)
                                    .lineLimit(1)
                            }
                            .padding(.leading, 7)
                            .padding(.trailing, 13)
                        } else {
                            HStack(spacing: 7) {
                                Image(systemName: "person.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(tokens.primaryText)
                                Text("Sign In")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(tokens.primaryText)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 14)
                        }
                    }
                    .frame(minHeight: 40)
                    .prismGlassPill(interactive: true)
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                tokens.glowAccent.opacity(tokens.isLight ? 0.65 : 0.88),
                                lineWidth: 1.3
                            )
                    )
                    .shadow(
                        color: tokens.glowAccent.opacity(tokens.isLight ? 0.16 : 0.40),
                        radius: 10,
                        y: 2
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(store.googleAccount.isSignedIn ? "Manage Google Account" : "Sign In")
            }
        }
    }

    // MARK: - Favorites Luminous Glass Card

    private func favoritesCardSection(tokens: PrismThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                HStack(spacing: 8) {
                    Image(systemName: "star.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(tokens.warning)
                        .shadow(color: tokens.warning.opacity(tokens.isLight ? 0.20 : 0.45), radius: 5)

                    Text("Favorites")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(tokens.primaryText)
                }

                Spacer()

                Button {
                    withAnimation(.snappy(duration: 0.22)) {
                        isEditingShortcuts.toggle()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(isEditingShortcuts ? "Done" : "Edit")
                            .font(.subheadline.weight(.semibold))
                        if !isEditingShortcuts {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                        }
                    }
                    .foregroundStyle(tokens.accent)
                    .frame(minWidth: 44, minHeight: 36, alignment: .trailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }

            LazyVGrid(columns: shortcutColumns, spacing: 14) {
                ForEach(Array(store.shortcutStore.shortcuts.enumerated()), id: \.element.id) { index, shortcut in
                    shortcutTile(shortcut: shortcut, index: index, tokens: tokens)
                        .onAppear {
                            store.shortcutStore.fetchFaviconIfNeeded(for: shortcut)
                        }
                }

                if isEditingShortcuts || store.shortcutStore.shortcuts.count < 8 {
                    Button {
                        draftTitle = ""
                        draftURL = ""
                        showAddShortcutSheet = true
                    } label: {
                        VStack(spacing: 7) {
                            Image(systemName: "plus")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(tokens.accent)
                                .frame(width: 60, height: 60)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(tokens.elevatedSurface.opacity(tokens.isLight ? 0.85 : 0.72))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(tokens.cardRimGlow, lineWidth: 1)
                                )

                            Text("Add")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(tokens.secondaryText)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding(16)
        .prismGlassCard(cornerRadius: 24)
    }

    private func shortcutTile(shortcut: StartPageShortcut, index: Int, tokens: PrismThemeTokens) -> some View {
        let cachedImage = store.shortcutStore.cachedFaviconsByHost[shortcut.host]
        let isDropTargeted = dropTargetShortcutID == shortcut.id
        let tileShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return ZStack(alignment: .topTrailing) {
            Button {
                if isEditingShortcuts {
                    draftTitle = shortcut.title
                    draftURL = shortcut.urlString
                    editingShortcut = shortcut
                } else if let url = shortcut.url {
                    store.navigate(to: url)
                }
            } label: {
                VStack(spacing: 7) {
                    ZStack {
                        if let cachedImage {
                            Image(uiImage: cachedImage)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        } else {
                            ZStack {
                                Circle()
                                    .fill(Color.prismHex(shortcut.brandHex).gradient)
                                    .frame(width: 38, height: 38)
                                Text(shortcut.monogram)
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .frame(width: 60, height: 60)
                    .background(
                        tileShape
                            .fill(tokens.elevatedSurface.opacity(tokens.isLight ? 0.90 : 0.78))
                    )
                    .overlay(
                        tileShape
                            .strokeBorder(
                                isDropTargeted ? tokens.accent : tokens.cardRimGlow,
                                lineWidth: isDropTargeted ? 2 : 1
                            )
                    )
                    .shadow(
                        color: Color.black.opacity(tokens.isLight ? 0.08 : 0.35),
                        radius: 6,
                        y: 3
                    )

                    Text(shortcut.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tokens.primaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .contextMenu {
                if let url = shortcut.url {
                    Button {
                        store.createTab(url: url, isIncognito: store.activeTab.isIncognito, activate: true)
                    } label: {
                        Label("Open in New Tab", systemImage: "plus.square.on.square")
                    }
                }

                Button {
                    draftTitle = shortcut.title
                    draftURL = shortcut.urlString
                    editingShortcut = shortcut
                } label: {
                    Label("Edit Shortcut", systemImage: "pencil")
                }

                if index > 0 {
                    Button {
                        withAnimation(.snappy) {
                            store.shortcutStore.moveShortcut(id: shortcut.id, by: -1)
                        }
                    } label: {
                        Label("Move Left", systemImage: "arrow.left")
                    }
                }

                if index < store.shortcutStore.shortcuts.count - 1 {
                    Button {
                        withAnimation(.snappy) {
                            store.shortcutStore.moveShortcut(id: shortcut.id, by: 1)
                        }
                    } label: {
                        Label("Move Right", systemImage: "arrow.right")
                    }
                }

                Button(role: .destructive) {
                    withAnimation(.snappy) {
                        store.shortcutStore.removeShortcut(id: shortcut.id)
                    }
                } label: {
                    Label("Remove Shortcut", systemImage: "trash")
                }
            }

            if isEditingShortcuts {
                Button {
                    withAnimation(.snappy) {
                        store.shortcutStore.removeShortcut(id: shortcut.id)
                    }
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.white, tokens.destructive)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .offset(x: 10, y: -12)
                .accessibilityLabel("Remove \(shortcut.title)")
            }
        }
        .draggable(shortcut.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let raw = items.first,
                  let sourceID = UUID(uuidString: raw),
                  sourceID != shortcut.id else {
                return false
            }
            withAnimation(.snappy) {
                store.shortcutStore.moveShortcut(from: sourceID, to: shortcut.id)
            }
            dropTargetShortcutID = nil
            return true
        } isTargeted: { targeted in
            if targeted {
                dropTargetShortcutID = shortcut.id
            } else if dropTargetShortcutID == shortcut.id {
                dropTargetShortcutID = nil
            }
        }
    }

    // MARK: - Privacy Report Luminous Glass Card

    private func privacyReportCard(tokens: PrismThemeTokens) -> some View {
        let isIncognito = store.activeTab.isIncognito
        let shieldColor = isIncognito ? tokens.incognitoAccent : tokens.accent
        let ringGlowColor = isIncognito ? tokens.incognitoAccent : tokens.glowAccent

        return Button {
            store.presentSheet(.siteMenu)
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                // Header row
                HStack(spacing: 8) {
                    Image(systemName: isIncognito
                        ? "lock.shield.fill"
                        : (store.globalAdBlockEnabled ? "shield.lefthalf.filled" : "shield.slash"))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(shieldColor)
                        .shadow(color: ringGlowColor.opacity(tokens.isLight ? 0.22 : 0.55), radius: 5)

                    Text("Privacy Report")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(tokens.primaryText)

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tokens.secondaryText)
                }

                // Content row: Circular glowing ring + count | hairline | Shield status & rule count
                HStack(alignment: .center, spacing: 12) {
                    HStack(spacing: 11) {
                        ZStack {
                            Circle()
                                .stroke(shieldColor.opacity(tokens.isLight ? 0.18 : 0.22), lineWidth: 5.5)

                            Circle()
                                .trim(from: 0, to: privacyRingProgress)
                                .stroke(
                                    AngularGradient(
                                        colors: [ringGlowColor.opacity(0.65), shieldColor, ringGlowColor],
                                        center: .center
                                    ),
                                    style: StrokeStyle(lineWidth: 5.5, lineCap: .round)
                                )
                                .rotationEffect(.degrees(-90))
                                .shadow(
                                    color: ringGlowColor.opacity(tokens.isLight ? 0.25 : 0.72),
                                    radius: 7
                                )

                            Circle()
                                .fill(shieldColor.opacity(tokens.isLight ? 0.10 : 0.12))
                                .padding(7)

                            Image(systemName: isIncognito ? "lock.shield.fill" : "checkmark.shield.fill")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(shieldColor)
                                .shadow(color: ringGlowColor.opacity(0.45), radius: 5)
                        }
                        .frame(width: 62, height: 62)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(store.trackerMonitor.sessionTotalBlocked)")
                                .font(.title2.weight(.bold).monospacedDigit())
                                .foregroundStyle(tokens.primaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)

                            Text("Trackers\nBlocked")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(tokens.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Rectangle()
                        .fill(tokens.hairline)
                        .frame(width: 1, height: 56)

                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: isIncognito ? "eye.slash.fill" : "checkmark.shield.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(shieldColor)
                            .padding(.top, 2)

                        VStack(alignment: .leading, spacing: 3) {
                            if isIncognito {
                                Text("Private session active")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(tokens.primaryText)
                                    .multilineTextAlignment(.leading)

                                Text("Zero cookies or history saved.")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(shieldColor)
                                    .multilineTextAlignment(.leading)
                            } else if store.globalAdBlockEnabled {
                                Text("PrismDM Shield active with")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(tokens.primaryText)
                                    .multilineTextAlignment(.leading)

                                Text(offlineRuleCountText)
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(shieldColor)
                                    .multilineTextAlignment(.leading)

                                if store.settings.youTubeAdShieldEnabled {
                                    Text("EasyList • EasyPrivacy • YouTube Ad-Free Shield")
                                        .font(.caption2)
                                        .foregroundStyle(tokens.secondaryText)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            } else {
                                Text("AdBlock paused")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(tokens.primaryText)

                                Text("Tap to configure Shield & YouTube Ad-Free protection.")
                                    .font(.caption2)
                                    .foregroundStyle(tokens.secondaryText)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .prismGlassCard(cornerRadius: 24, bottomGlow: true)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Privacy Report")
        .accessibilityHint("Opens Shield and Site Controls")
    }

    // MARK: - Quick Actions (2x2 Rim-Lit Glass Pills)

    private func quickActionsSection(tokens: PrismThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "bolt.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tokens.warning)
                    .shadow(color: tokens.warning.opacity(tokens.isLight ? 0.20 : 0.45), radius: 5)

                Text("Quick Actions")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(tokens.primaryText)
            }
            .padding(.horizontal, 2)

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                quickActionTile(title: "Downloads", icon: "arrow.down.to.line", tokens: tokens, action: onOpenDownloads)
                quickActionTile(title: "Vault", icon: "lock.fill", tokens: tokens, action: onOpenVault)
                quickActionTile(title: "Library", icon: "books.vertical.fill", tokens: tokens) {
                    store.presentSheet(.bookmarksHistory)
                }
                quickActionTile(title: "Scan QR", icon: "qrcode.viewfinder", tokens: tokens) {
                    store.presentSheet(.qrScanner)
                }
            }
        }
    }

    private func quickActionTile(
        title: String,
        icon: String,
        tokens: PrismThemeTokens,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(tokens.accent)
                    .shadow(color: tokens.glowAccent.opacity(tokens.isLight ? 0.15 : 0.45), radius: 5)
                    .frame(width: 24)

                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tokens.primaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tokens.secondaryText)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 54)
            .prismGlassCard(cornerRadius: 20)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.borderless)
    }

    // MARK: - Bookmarks

    private func bookmarksSection(tokens: PrismThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Bookmarks")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(tokens.primaryText)
                Spacer()
                Button("Show All") {
                    store.presentSheet(.bookmarksHistory)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tokens.accent)
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 2)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(bookmarks.prefix(6)) { bookmark in
                    Button {
                        if let url = URL(string: bookmark.urlString) {
                            store.navigate(to: url)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(bookmark.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(tokens.primaryText)
                                .lineLimit(1)
                            Text(URL(string: bookmark.urlString)?.host ?? bookmark.urlString)
                                .font(.caption2)
                                .foregroundStyle(tokens.secondaryText)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .prismGlassCard(cornerRadius: 18)
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    // MARK: - Shortcut Editor Sheet

    private func shortcutEditorSheet(isEditingExisting: Bool, existingID: UUID? = nil) -> some View {
        NavigationStack {
            Form {
                Section("Shortcut Details") {
                    TextField("Title (e.g. YouTube)", text: $draftTitle)
                    TextField("URL (e.g. https://youtube.com)", text: $draftURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                .prismGlassListRow()

                if isEditingExisting {
                    Section {
                        Button("Reset All Shortcuts to Defaults", role: .destructive) {
                            showResetShortcutsConfirm = true
                        }
                    }
                    .prismGlassListRow()
                }
            }
            .prismThemedScrollChrome()
            .navigationTitle(isEditingExisting ? "Edit Shortcut" : "Add Shortcut")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        showAddShortcutSheet = false
                        editingShortcut = nil
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if isEditingExisting, let existingID {
                            store.shortcutStore.updateShortcut(id: existingID, title: draftTitle, rawURL: draftURL)
                            editingShortcut = nil
                        } else {
                            store.shortcutStore.addShortcut(title: draftTitle, rawURL: draftURL)
                            showAddShortcutSheet = false
                        }
                    }
                    .disabled(draftURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog(
                "Reset all shortcuts to defaults?",
                isPresented: $showResetShortcutsConfirm,
                titleVisibility: .visible
            ) {
                Button("Reset All Shortcuts", role: .destructive) {
                    store.shortcutStore.resetToDefaults()
                    editingShortcut = nil
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .presentationDetents([.medium])
    }
}
