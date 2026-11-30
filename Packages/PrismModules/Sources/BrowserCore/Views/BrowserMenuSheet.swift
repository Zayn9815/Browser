import ParallelDownloader
import PrismCore
import SwiftUI

public struct BrowserMenuSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable private var store: BrowserStore
    @Bindable private var downloadStore: ParallelDownloadStore
    @State private var themeEngine = PrismThemeEngine.shared
    @State private var showMoreOptions = false

    private let onOpenDownloads: () -> Void
    private let onOpenVault: () -> Void
    private let onOpenSettings: () -> Void

    private let navGridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    public init(
        store: BrowserStore,
        downloadStore: ParallelDownloadStore,
        onOpenDownloads: @escaping () -> Void,
        onOpenVault: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.store = store
        self.downloadStore = downloadStore
        self.onOpenDownloads = onOpenDownloads
        self.onOpenVault = onOpenVault
        self.onOpenSettings = onOpenSettings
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
                    quickGridCard(tokens: tokens)
                    pageToolsSection(tokens: tokens)
                    moreOptionsSection(tokens: tokens)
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

    // MARK: - Header Row

    private func headerRow(tokens: PrismThemeTokens) -> some View {
        ZStack {
            Text("Menu")
                .font(.title2.weight(.bold))
                .foregroundStyle(tokens.primaryText)

            HStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text("Done")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tokens.primaryText)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(tokens.cardSurface)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            tokens.glowAccent.opacity(0.95),
                                            tokens.accent.opacity(0.75),
                                            tokens.glowAccent.opacity(0.85),
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1.35
                                )
                        )
                        .shadow(
                            color: tokens.glowAccent.opacity(tokens.isLight ? 0.25 : 0.48),
                            radius: 10,
                            y: 2
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 4)
    }

    // MARK: - 4x2 Quick Grid Card

    private func quickGridCard(tokens: PrismThemeTokens) -> some View {
        LazyVGrid(columns: navGridColumns, spacing: 16) {
            navTile(
                title: "Downloads",
                icon: "arrow.down.circle.fill",
                badgeCount: downloadStore.activeCount,
                tokens: tokens
            ) {
                onOpenDownloads()
            }

            navTile(
                title: "Vault",
                icon: "lock.doc.fill",
                tokens: tokens
            ) {
                onOpenVault()
            }

            navTile(
                title: "Library",
                icon: "books.vertical.fill",
                tokens: tokens
            ) {
                store.presentSheet(.bookmarksHistory)
            }

            navTile(
                title: "Settings",
                icon: "gearshape.fill",
                tokens: tokens
            ) {
                onOpenSettings()
            }

            navTile(
                title: "New Tab",
                icon: "plus.square.fill",
                tokens: tokens
            ) {
                dismiss()
                store.createTab(url: nil, isIncognito: false, activate: true)
            }

            navTile(
                title: "Private",
                icon: "eye.slash.fill",
                tintOverride: tokens.incognitoAccent,
                glowOverride: tokens.incognitoAccent,
                tokens: tokens
            ) {
                dismiss()
                store.createTab(url: nil, isIncognito: true, activate: true)
            }

            navTile(
                title: "Scan QR",
                icon: "qrcode.viewfinder",
                tokens: tokens
            ) {
                store.presentSheet(.qrScanner)
            }

            navTile(
                title: "Tabs",
                icon: "square.on.square.fill",
                badgeCount: store.tabs.count,
                tokens: tokens
            ) {
                dismiss()
                store.isTabGridPresented = true
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 18)
        .prismGlassCard(cornerRadius: 24)
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(tokens.cardRimGlow, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    private func navTile(
        title: String,
        icon: String,
        badgeCount: Int = 0,
        tintOverride: Color? = nil,
        glowOverride: Color? = nil,
        tokens: PrismThemeTokens,
        action: @escaping () -> Void
    ) -> some View {
        let iconTint = tintOverride ?? tokens.accent
        let tileGlow = glowOverride ?? tokens.glowAccent
        let tileShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        return Button(action: action) {
            VStack(spacing: 7) {
                ZStack(alignment: .topTrailing) {
                    ZStack {
                        tileShape
                            .fill(
                                LinearGradient(
                                    colors: [
                                        tokens.elevatedSurface.opacity(tokens.isLight ? 0.92 : 0.88),
                                        tokens.cardSurface.opacity(tokens.isLight ? 0.82 : 0.72),
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .overlay(
                                tileShape
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [
                                                tokens.glassStroke.opacity(0.85),
                                                tileGlow.opacity(tokens.isLight ? 0.25 : 0.36),
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: 1
                                    )
                            )
                            .shadow(
                                color: tileGlow.opacity(tokens.isLight ? 0.14 : 0.26),
                                radius: 8,
                                y: 3
                            )

                        Image(systemName: icon)
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(iconTint)
                            .shadow(
                                color: tileGlow.opacity(tokens.isLight ? 0.15 : 0.35),
                                radius: 6
                            )
                    }
                    .frame(width: 56, height: 56)

                    if badgeCount > 0 {
                        Text("\(badgeCount)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(tokens.accentText)
                            .frame(minWidth: 20, minHeight: 20)
                            .padding(.horizontal, badgeCount > 9 ? 5 : 0)
                            .background(tokens.accent, in: Capsule())
                            .shadow(
                                color: tokens.glowAccent.opacity(tokens.isLight ? 0.25 : 0.55),
                                radius: 6
                            )
                            .offset(x: 6, y: -6)
                    }
                }

                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tokens.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Page Tools Section

    private func pageToolsSection(tokens: PrismThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "Page Tools", tokens: tokens)

            VStack(spacing: 0) {
                pageToolRow(
                    icon: "shield.lefthalf.filled",
                    title: "Shield & Site Controls",
                    subtitle: "Manage site permissions and protection",
                    badgeText: store.activeTab.blockedTrackerCount > 0
                        ? "\(store.activeTab.blockedTrackerCount)"
                        : nil,
                    tokens: tokens
                ) {
                    store.presentSheet(.siteMenu)
                }

                rowDivider(tokens: tokens)

                pageToolRow(
                    icon: "puzzlepiece.extension.fill",
                    title: "Extensions",
                    subtitle: "Enhance your browsing experience",
                    badgeText: store.activeExtensionCount > 0
                        ? "\(store.activeExtensionCount) active"
                        : nil,
                    tokens: tokens
                ) {
                    store.presentSheet(.extensionsManager)
                }

                rowDivider(tokens: tokens)

                pageToolRow(
                    icon: "wrench.and.screwdriver.fill",
                    title: "Web DevTools",
                    subtitle: "Inspect, edit and debug",
                    tokens: tokens
                ) {
                    store.presentSheet(.devToolsDrawer)
                }

                rowDivider(tokens: tokens)

                pageToolRow(
                    icon: "translate",
                    title: "Translate Page",
                    subtitle: "Read in your language",
                    isDisabled: !hasLoadedPage,
                    tokens: tokens
                ) {
                    dismiss()
                    store.translateActivePage()
                }

                rowDivider(tokens: tokens)

                pageToolRow(
                    icon: "book.fill",
                    title: "Open Reader Mode",
                    subtitle: "Clean view for better reading",
                    isDisabled: !hasLoadedPage,
                    tokens: tokens
                ) {
                    dismiss()
                    Task { await store.extractReaderArticle() }
                }

                rowDivider(tokens: tokens)

                pageToolRow(
                    icon: "magnifyingglass",
                    title: "Find in Page",
                    subtitle: "Search within this page",
                    isDisabled: !hasLoadedPage,
                    tokens: tokens
                ) {
                    dismiss()
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(250))
                        store.findInPageService.presentNativeFindNavigator(
                            in: store.webViewPool.existingWebView(for: store.activeTabID)
                        )
                    }
                }

                rowDivider(tokens: tokens)

                pageToolRow(
                    icon: "house",
                    title: "Go to Start Page / Home",
                    subtitle: "Return to homepage",
                    tokens: tokens
                ) {
                    dismiss()
                    store.navigateToHomepage()
                }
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

    // MARK: - More Options Glowing Pill & Expanded Card

    private func moreOptionsSection(tokens: PrismThemeTokens) -> some View {
        VStack(spacing: 12) {
            Button {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                    showMoreOptions.toggle()
                }
            } label: {
                ZStack {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tokens.accent)
                            .shadow(
                                color: tokens.glowAccent.opacity(tokens.isLight ? 0.20 : 0.50),
                                radius: 6
                            )
                        Text("More Options")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tokens.primaryText)
                    }

                    HStack {
                        Spacer()
                        Image(systemName: showMoreOptions ? "chevron.up" : "chevron.down")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(tokens.secondaryText)
                    }
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(
                    Capsule()
                        .fill(tokens.cardSurface)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    tokens.glowAccent.opacity(0.90),
                                    tokens.accent.opacity(0.65),
                                    tokens.glowAccent.opacity(0.85),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            lineWidth: 1.35
                        )
                )
                .shadow(
                    color: tokens.glowAccent.opacity(tokens.isLight ? 0.20 : 0.40),
                    radius: 12,
                    y: 2
                )
            }
            .buttonStyle(.plain)

            if showMoreOptions {
                VStack(spacing: 0) {
                    pageToolRow(
                        icon: "bookmark.fill",
                        title: "Add Bookmark",
                        subtitle: "Save this page to Library",
                        isDisabled: !hasLoadedPage,
                        tokens: tokens
                    ) {
                        store.bookmarkActivePage()
                        dismiss()
                    }

                    rowDivider(tokens: tokens)

                    pageToolRow(
                        icon: "square.and.arrow.down.on.square",
                        title: "Save Page Offline",
                        subtitle: "Export .webarchive to Vault",
                        isDisabled: !hasLoadedPage,
                        tokens: tokens
                    ) {
                        dismiss()
                        Task { await store.exportCurrentPageAsWebArchive() }
                    }

                    rowDivider(tokens: tokens)

                    if let url = store.activeTab.currentURL {
                        ShareLink(item: url) {
                            pageToolRowContent(
                                icon: "square.and.arrow.up",
                                title: "Share Page",
                                subtitle: "Share link with apps and contacts",
                                badgeText: nil,
                                isDisabled: false,
                                tokens: tokens
                            )
                        }
                        .buttonStyle(.plain)
                    } else {
                        pageToolRowContent(
                            icon: "square.and.arrow.up",
                            title: "Share Page",
                            subtitle: "Share link with apps and contacts",
                            badgeText: nil,
                            isDisabled: true,
                            tokens: tokens
                        )
                    }

                    rowDivider(tokens: tokens)

                    pageToolRow(
                        icon: "desktopcomputer",
                        title: "Request Desktop Site",
                        subtitle: store.activeTab.preferDesktopUserAgent
                            ? "Desktop layout active on this tab"
                            : "Load desktop version of this page",
                        badgeText: store.activeTab.preferDesktopUserAgent ? "On" : nil,
                        isDisabled: !hasLoadedPage,
                        tokens: tokens
                    ) {
                        store.toggleActiveTabDesktopUserAgent()
                    }

                    rowDivider(tokens: tokens)

                    pageToolRow(
                        icon: "moon.stars.fill",
                        title: "Dark Mode on This Site",
                        subtitle: store.isActiveTabDarkModeEnabled
                            ? "Dark appearance active on this site"
                            : "Apply dark theme to this website",
                        badgeText: store.isActiveTabDarkModeEnabled ? "On" : nil,
                        isDisabled: !hasLoadedPage,
                        tokens: tokens
                    ) {
                        store.toggleActiveSiteDarkMode()
                    }

                    rowDivider(tokens: tokens)

                    pageToolRow(
                        icon: "arrow.down.to.line.circle.fill",
                        title: "Download via yt-dlp",
                        subtitle: "Extract video or audio streams from this page",
                        isDisabled: !hasLoadedPage,
                        tokens: tokens
                    ) {
                        guard let pageURL = store.activeTab.currentURL else { return }
                        dismiss()
                        let ua = store.webViewPool.existingWebView(for: store.activeTabID)?.customUserAgent
                        let ctx = BrowserSessionContext(
                            userAgent: ua,
                            pageReferer: pageURL,
                            isIncognito: store.activeTab.isIncognito
                        )
                        store.onOpenYTDLPPicker?(pageURL, ctx)
                    }
                }
                .padding(.vertical, 4)
                .prismGlassCard(cornerRadius: 24)
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(tokens.cardRimGlow, lineWidth: 1)
                        .allowsHitTesting(false)
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // MARK: - Reusable Components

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
                .font(.title3.weight(.bold))
                .foregroundStyle(tokens.primaryText)
        }
        .padding(.horizontal, 4)
    }

    private func pageToolRow(
        icon: String,
        title: String,
        subtitle: String,
        badgeText: String? = nil,
        isDisabled: Bool = false,
        tokens: PrismThemeTokens,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            pageToolRowContent(
                icon: icon,
                title: title,
                subtitle: subtitle,
                badgeText: badgeText,
                isDisabled: isDisabled,
                tokens: tokens
            )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }

    private func pageToolRowContent(
        icon: String,
        title: String,
        subtitle: String,
        badgeText: String?,
        isDisabled: Bool,
        tokens: PrismThemeTokens
    ) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tokens.accent)
                .frame(width: 28, alignment: .center)
                .shadow(
                    color: tokens.glowAccent.opacity(isDisabled ? 0 : (tokens.isLight ? 0.12 : 0.32)),
                    radius: 5
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tokens.primaryText)
                    .lineLimit(1)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(tokens.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let badgeText {
                Text(badgeText)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(tokens.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tokens.accent.opacity(0.16), in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(tokens.accent.opacity(0.40), lineWidth: 0.75)
                    )
            }

            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tokens.tertiaryText)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .opacity(isDisabled ? 0.42 : 1.0)
    }

    private func rowDivider(tokens: PrismThemeTokens) -> some View {
        Rectangle()
            .fill(tokens.hairline)
            .frame(height: 0.6)
            .padding(.horizontal, 16)
    }
}
