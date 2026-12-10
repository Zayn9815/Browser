import AdBlockEngine
import ExtensionEngine
import MediaInterceptor
import ParallelDownloader
import PrismCore
import PrismPlayer
import SDMCore
import SwiftData
import SwiftUI
@preconcurrency import Translation
import VaultManager
import WebKit

public enum PrismShellTab: Hashable, Sendable {
    case browser
    case downloads
    case vault
    case settings
}

public struct BrowserShellView<DownloadsContent: View, BrowserOverlayContent: View>: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \BookmarkRecord.createdAt, order: .reverse) private var bookmarks: [BookmarkRecord]

    @Bindable public var store: BrowserStore
    @Bindable public var downloadStore: ParallelDownloadStore
    @Bindable public var audioCenter: BackgroundAudioCenter
    @Binding public var selectedTab: PrismShellTab

    @State private var themeEngine = PrismThemeEngine.shared

    private let onPlayVaultMedia: ((URL, String) -> Void)?
    private let downloadsTabContent: () -> DownloadsContent
    private let browserOverlayContent: () -> BrowserOverlayContent

    @State private var promptInputText = ""
    @State private var authUsername = ""
    @State private var authPassword = ""
    @State private var lastPresentedWasPopup = false

    public init(
        store: BrowserStore,
        downloadStore: ParallelDownloadStore,
        audioCenter: BackgroundAudioCenter = .shared,
        selectedTab: Binding<PrismShellTab>,
        onPlayVaultMedia: ((URL, String) -> Void)? = nil,
        @ViewBuilder downloadsTabContent: @escaping () -> DownloadsContent,
        @ViewBuilder browserOverlayContent: @escaping () -> BrowserOverlayContent
    ) {
        self.store = store
        self.downloadStore = downloadStore
        self.audioCenter = audioCenter
        self._selectedTab = selectedTab
        self.onPlayVaultMedia = onPlayVaultMedia
        self.downloadsTabContent = downloadsTabContent
        self.browserOverlayContent = browserOverlayContent
    }

    private var shouldShowTransferMiniBar: Bool {
        downloadStore.activeCount > 0 || audioCenter.hasActiveTrack
    }

    private var isTopBarMode: Bool {
        store.settings.searchBarPosition == .top
    }

    private var isPrivateTabLocked: Bool {
        store.activeTab.isIncognito && !store.authService.isPrivateUnlocked
    }

    private var isActiveTabStartPage: Bool {
        let trimmed = store.activeTab.urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty || trimmed.hasPrefix("about:blank")
    }

    private var chromeAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .snappy(duration: 0.22)
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        browserViewport(tokens: tokens)
            .tint(tokens.accent)
            .onAppear {
                store.attachModelContext(modelContext)
                downloadStore.attachModelContext(modelContext)
                syncSelectedTabToSheet(selectedTab)
            }
            .onChange(of: selectedTab) { _, newTab in
                syncSelectedTabToSheet(newTab)
            }
            .onChange(of: isActiveTabStartPage) { _, onStartPage in
                if onStartPage && store.isChromeMinimized {
                    withAnimation(chromeAnimation) {
                        store.isChromeMinimized = false
                    }
                }
            }
            .onChange(of: store.activeSheet?.id) { _, _ in
                if let sheet = store.activeSheet {
                    lastPresentedWasPopup = sheet.isPopup
                    switch sheet {
                    case .downloads:
                        if selectedTab != .downloads { selectedTab = .downloads }
                    case .vault:
                        if selectedTab != .vault { selectedTab = .vault }
                    case .settings:
                        if selectedTab != .settings { selectedTab = .settings }
                    default:
                        break
                    }
                }
            }
            .translationTask(store.translationService.configuration) { [translationService = store.translationService] session in
                do {
                    let generationID = await MainActor.run { translationService.activeGenerationID }
                    let expectedURL = await MainActor.run { translationService.activeTargetURL }
                    let segments = try await translationService.collectTranslatableSegments()
                    guard !segments.isEmpty else {
                        await translationService.finishWithNoTextFound()
                        return
                    }
                    let translated = try await PageTranslationService.translateSegments(segments, using: session)
                    try await translationService.applyTranslatedSegments(
                        translated,
                        generationID: generationID,
                        expectedURL: expectedURL
                    )
                } catch {
                    await translationService.handleTranslationError(error)
                }
            }
            .sheet(
                item: $store.activeSheet,
                onDismiss: {
                    let wasPopup = lastPresentedWasPopup
                    lastPresentedWasPopup = false
                    if store.pendingSheet == nil && selectedTab != .browser {
                        selectedTab = .browser
                    }
                    store.handleSheetDismissed(wasPopup: wasPopup)
                }
            ) { sheet in
                activeSheetContent(for: sheet, tokens: tokens)
            }
            .fullScreenCover(isPresented: $store.isTabGridPresented) {
                TabGridSwitcherView(store: store)
            }
            .modifier(BrowserDialogAlertModifier(
                store: store,
                promptInputText: $promptInputText,
                authUsername: $authUsername,
                authPassword: $authPassword
            ))
    }

    private func syncSelectedTabToSheet(_ tab: PrismShellTab) {
        switch tab {
        case .downloads:
            store.presentSheet(.downloads)
        case .vault:
            store.presentSheet(.vault)
        case .settings:
            store.presentSheet(.settings)
        case .browser:
            if let current = store.activeSheet {
                switch current {
                case .downloads, .vault, .settings:
                    store.activeSheet = nil
                default:
                    break
                }
            }
        }
    }

    @ViewBuilder
    private func activeSheetContent(for sheet: PrismActiveSheet, tokens: PrismThemeTokens) -> some View {
        switch sheet {
        case .downloads:
            downloadsTabContent()
                .prismThemedSheetChrome()

        case .vault:
            VaultBrowserView(
                authService: store.authService,
                audioCenter: audioCenter,
                onPlayMediaFile: onPlayVaultMedia,
                onDismiss: {
                    selectedTab = .browser
                    store.activeSheet = nil
                }
            )
            .prismThemedSheetChrome()

        case .settings:
            BrowserSettingsView(
                store: store,
                downloadStore: downloadStore,
                onDismiss: {
                    selectedTab = .browser
                    store.activeSheet = nil
                }
            )
            .prismThemedSheetChrome()

        case .browserMenu:
            BrowserMenuSheet(
                store: store,
                downloadStore: downloadStore,
                onOpenDownloads: { store.presentSheet(.downloads) },
                onOpenVault: { store.presentSheet(.vault) },
                onOpenSettings: { store.presentSheet(.settings) }
            )

        case .tabHistory:
            tabHistorySheet(tokens: tokens)

        case .qrScanner:
            QRCodeScannerSheet { scannedPayload in
                store.navigate(toInput: scannedPayload)
            }
            .prismThemedSheetChrome()

        case .siteMenu:
            ShieldAndSiteMenuSheet(store: store)

        case .bookmarksHistory:
            BookmarksAndHistorySheet { url in
                store.navigate(to: url)
            }

        case .googleSignIn:
            GoogleSignInSheet(
                accountManager: store.googleAccount,
                openAccountManagement: store.openGoogleAccountManagement,
                onComplete: { message in
                    store.showToast(message)
                }
            )
            .prismThemedSheetChrome()

        case .popup(let session):
            PopupWebViewSheet(session: session) {
                store.activeSheet = nil
            }
            .prismThemedSheetChrome()

        case .reader(let article):
            ReaderModeSheet(article: article) { linkURL in
                store.activeSheet = nil
                store.navigate(to: linkURL)
            }
            .prismThemedSheetChrome()

        case .extensionsManager:
            ExtensionsManagerSheet(
                coordinator: store.extensionCoordinator,
                activeTabGrants: store.activeTabGrants,
                activeTabID: store.activeTabID,
                activePageURL: store.activeTab.currentURL,
                isIncognito: store.activeTab.isIncognito,
                isDeveloperMode: store.settings.developerModeEnabled,
                onSelectExtension: { extID in
                    store.presentSheet(.extensionDetail(extID))
                },
                onOpenInstallReview: { packageURL in
                    store.presentSheet(.extensionInstallReview(packageURL))
                },
                onOpenPopup: { extID in
                    store.presentSheet(.extensionPopup(extID))
                }
            )

        case .extensionDetail(let extID):
            ExtensionDetailSheet(
                coordinator: store.extensionCoordinator,
                extensionID: extID,
                isDeveloperMode: store.settings.developerModeEnabled,
                onOpenCodeEditor: { targetID in
                    store.presentSheet(.extensionCodeEditor(targetID))
                },
                onOpenPopup: { targetID in
                    store.presentSheet(.extensionPopup(targetID))
                }
            )

        case .extensionInstallReview(let packageURL):
            ExtensionInstallReviewSheet(
                coordinator: store.extensionCoordinator,
                packageURL: packageURL
            ) { installed in
                store.showToast("Installed \(installed.name)")
            }

        case .extensionPopup(let extID):
            ExtensionPopupSheet(
                coordinator: store.extensionCoordinator,
                extensionID: extID
            )

        case .devToolsDrawer:
            DevToolsDrawerView(
                sessionStore: store.devToolsStore,
                settings: Binding(
                    get: { store.settings },
                    set: { newValue in
                        store.settings = newValue
                        store.settings.save()
                        store.devToolsStore.preserveLogsOnNavigate = newValue.devToolsPreserveLogsOnNavigate
                        store.webViewPool.applyDeveloperModeEnabled(
                            newValue.developerModeEnabled || newValue.webInspectorEnabled
                        )
                    }
                ),
                onReloadPage: {
                    store.reloadOrStop()
                }
            )
            .prismThemedSheetChrome()

        case .extensionCodeEditor(let extID):
            let matchedExt = store.extensionCoordinator.extensions.first(where: { $0.id == extID })
            let record = UnpackedExtensionRecord(
                id: extID,
                name: matchedExt?.name ?? extID,
                version: matchedExt?.version ?? "1.0.0",
                description: matchedExt?.description ?? "",
                isEnabled: matchedExt?.isEnabled ?? true,
                source: .localArchive
            )
            ExtensionCodeEditorSheet(
                extensionRecord: record,
                onSaveAndHotReload: { updated in
                    var mutable = updated
                    let webViews = store.tabs.compactMap { store.webViewPool.existingWebView(for: $0.id) }
                    let result = await ExtensionHotReloader.shared.hotReload(
                        extensionRecord: &mutable,
                        liveWebViews: webViews
                    )
                    await store.extensionCoordinator.syncUnpackedExtensions()
                    return result
                }
            )
            .prismThemedSheetChrome()
        }
    }

    private func browserViewport(tokens: PrismThemeTokens) -> some View {
        let onStartPage = isActiveTabStartPage
        return ZStack {
            // Lightweight base canvas; StartPageView and VaultLockOverlayView render their own atmospheric backdrop
            tokens.canvasBackground
                .ignoresSafeArea()

            // Primary content canvas: Private Lock, Start Page, or WebView
            if isPrivateTabLocked {
                ZStack(alignment: .bottom) {
                    VaultLockOverlayView(
                        authService: store.authService,
                        title: "Private Tab Locked",
                        subtitle: "Authenticate to resume your Private Incognito session."
                    )

                    Button {
                        store.switchToNormalTab()
                    } label: {
                        Label("Switch to Normal Tabs", systemImage: "square.on.square")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tokens.primaryText)
                            .padding(.horizontal, PrismChromeMetrics.spacingLG)
                            .frame(minHeight: PrismChromeMetrics.minTapTarget)
                            .prismGlassPill(interactive: true)
                    }
                    .buttonStyle(.borderless)
                    .padding(.bottom, PrismChromeMetrics.spacingXXL)
                }
            } else if onStartPage {
                StartPageView(
                    store: store,
                    bookmarks: bookmarks,
                    onOpenDownloads: { store.presentSheet(.downloads) },
                    onOpenVault: { store.presentSheet(.vault) },
                    onOpenSettings: { store.presentSheet(.settings) }
                )
            } else {
                PrismWebViewRepresentable(
                    webView: store.activeWebView(),
                    onStateChanged: { update in
                        store.handleWebViewUpdate(update, for: store.activeTabID)
                    },
                    onScrollDirectionChanged: { scrollingDown in
                        guard store.settings.autoHideToolbarOnScroll else {
                            if store.isChromeMinimized { store.isChromeMinimized = false }
                            return
                        }
                        guard !store.isOmniboxExpanded, store.isChromeMinimized != scrollingDown else { return }
                        withAnimation(chromeAnimation) {
                            store.isChromeMinimized = scrollingDown
                        }
                    }
                )
                .ignoresSafeArea(edges: .bottom)
            }

            // Tap-to-dismiss scrim behind expanded omnibox
            if store.isOmniboxExpanded && !isPrivateTabLocked {
                Color.black.opacity(0.28)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(chromeAnimation) {
                            store.isOmniboxExpanded = false
                            store.omniboxText = onStartPage ? "" : store.activeTab.urlString
                        }
                    }
                    .transition(.opacity)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if !isPrivateTabLocked {
                topChrome(tokens: tokens)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isPrivateTabLocked {
                bottomChrome(tokens: tokens)
            }
        }
        .prismIgnoreKeyboardBottom(!store.isOmniboxExpanded)
    }

    @ViewBuilder
    private func topChrome(tokens: PrismThemeTokens) -> some View {
        VStack(spacing: PrismChromeMetrics.spacingSM) {
            if isTopBarMode {
                if !store.isChromeMinimized || store.isOmniboxExpanded || isActiveTabStartPage {
                    FloatingOmniboxBar(
                        store: store,
                        isTopMode: true,
                        activeDownloadCount: downloadStore.activeCount
                    )
                    .transition(.move(edge: .top).combined(with: .opacity))
                } else {
                    collapsedRevealPill(tokens: tokens)
                        .padding(.top, PrismChromeMetrics.spacingXS)
                        .transition(.opacity)
                }
            }

            if store.translationService.isBannerVisible && !store.isOmniboxExpanded {
                translationBanner(tokens: tokens)
                    .padding(.horizontal, PrismChromeMetrics.spacingLG)
                    .padding(.top, isTopBarMode ? 0 : PrismChromeMetrics.spacingSM)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if let toast = store.statusToastMessage {
                Text(toast)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tokens.primaryText)
                    .padding(.horizontal, PrismChromeMetrics.spacingLG)
                    .padding(.vertical, PrismChromeMetrics.spacingSM)
                    .prismGlassPill()
                    .padding(.top, isTopBarMode ? 0 : PrismChromeMetrics.spacingSM)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    @ViewBuilder
    private func bottomChrome(tokens: PrismThemeTokens) -> some View {
        VStack(spacing: PrismChromeMetrics.spacingSM) {
            // Defer floating media and transfer overlays while the keyboard & omnibox are expanded
            // so nothing overlaps above the keyboard on compact iPhones.
            if !store.isOmniboxExpanded {
                browserOverlayContent()

                if shouldShowTransferMiniBar {
                    TransferMiniBarView(
                        downloadStore: downloadStore,
                        audioCenter: audioCenter,
                        onOpenDownloads: { store.presentSheet(.downloads) }
                    )
                    .padding(.horizontal, PrismChromeMetrics.spacingLG)
                    .padding(.bottom, isTopBarMode ? PrismChromeMetrics.spacingSM : 0)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }

            // Bottom Omnibox + 4-Button Navigation Dock positioned cleanly above the Home Indicator
            if !isTopBarMode {
                if !store.isChromeMinimized || store.isOmniboxExpanded || isActiveTabStartPage {
                    FloatingOmniboxBar(
                        store: store,
                        isTopMode: false,
                        activeDownloadCount: downloadStore.activeCount
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    collapsedRevealPill(tokens: tokens)
                        .padding(.bottom, PrismChromeMetrics.spacingSM)
                        .transition(.opacity)
                }
            }
        }
        .padding(.top, PrismChromeMetrics.spacingXS)
    }

    private func tabHistorySheet(tokens: PrismThemeTokens) -> some View {
        let lists = store.backForwardHistoryItems()
        return NavigationStack {
            List {
                if !lists.forward.isEmpty {
                    Section("Forward") {
                        ForEach(lists.forward) { item in
                            Button {
                                store.goToHistoryItem(item)
                                store.activeSheet = nil
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(tokens.primaryText)
                                        .lineLimit(1)
                                    Text(item.urlString)
                                        .font(.caption2)
                                        .foregroundStyle(tokens.secondaryText)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    .prismGlassListRow()
                }

                if !lists.back.isEmpty {
                    Section("Back") {
                        ForEach(lists.back) { item in
                            Button {
                                store.goToHistoryItem(item)
                                store.activeSheet = nil
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(tokens.primaryText)
                                        .lineLimit(1)
                                    Text(item.urlString)
                                        .font(.caption2)
                                        .foregroundStyle(tokens.secondaryText)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    .prismGlassListRow()
                }

                if lists.back.isEmpty && lists.forward.isEmpty {
                    ContentUnavailableView("No Tab History", systemImage: "clock")
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .prismThemedScrollChrome()
            .navigationTitle("Tab History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { store.activeSheet = nil }
                        .fontWeight(.semibold)
                }
            }
        }
        .prismThemedSheetChrome()
        .presentationDetents([.medium, .large])
    }

    private func translationBanner(tokens: PrismThemeTokens) -> some View {
        let svc = store.translationService
        return HStack(spacing: PrismChromeMetrics.spacingSM) {
            if svc.isTranslating {
                ProgressView()
                    .controlSize(.small)
                    .tint(tokens.accent)
            } else {
                Image(systemName: "translate")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tokens.accent)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(svc.statusMessage ?? "Translate to \(svc.selectedTarget.displayName)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tokens.primaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Menu {
                ForEach(TranslationTargetLanguage.supported) { lang in
                    Button {
                        store.translateActivePage(target: lang)
                    } label: {
                        HStack {
                            Text(lang.displayName)
                            if lang == svc.selectedTarget {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Text(svc.selectedTarget.code.uppercased())
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tokens.accentText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(tokens.accent, in: Capsule())
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }

            if svc.isShowingTranslated {
                Button("Original") {
                    store.restoreOriginalActivePage()
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tokens.primaryText)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.borderless)
            } else if svc.showGoogleFallbackOffer {
                Button("Google") {
                    store.openGoogleTranslateFallback()
                }
                .font(.caption2.weight(.bold))
                .foregroundStyle(tokens.accent)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.borderless)
            }

            Button {
                svc.dismissBanner()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(tokens.secondaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss Translation Banner")
        }
        .padding(.leading, PrismChromeMetrics.spacingLG)
        .padding(.trailing, PrismChromeMetrics.spacingXS)
        .frame(minHeight: PrismChromeMetrics.minTapTarget)
        .prismGlassPill()
    }

    private func collapsedRevealPill(tokens: PrismThemeTokens) -> some View {
        Button {
            withAnimation(chromeAnimation) {
                store.isChromeMinimized = false
            }
        } label: {
            HStack(spacing: PrismChromeMetrics.spacingSM) {
                Image(systemName: store.activeTab.hasOnlySecureContent ? "lock.fill" : "globe")
                    .font(PrismChromeMetrics.compactIconFont)
                Text(store.activeTab.displayHost)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(tokens.primaryText)
            .padding(.horizontal, PrismChromeMetrics.spacingLG)
            .frame(
                minWidth: PrismChromeMetrics.minTapTarget,
                minHeight: PrismChromeMetrics.minTapTarget
            )
            .prismGlassPill(interactive: true)
            .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
    }
}

private extension View {
    @ViewBuilder
    func prismIgnoreKeyboardBottom(_ ignore: Bool) -> some View {
        if ignore {
            self.ignoresSafeArea(.keyboard, edges: .bottom)
        } else {
            self
        }
    }
}

// MARK: - Native SwiftUI Dialogs for JS Alert / Confirm / Prompt / HTTP Auth

private struct BrowserDialogAlertModifier: ViewModifier {
    @Bindable var store: BrowserStore
    @Binding var promptInputText: String
    @Binding var authUsername: String
    @Binding var authPassword: String

    func body(content: Content) -> some View {
        content
            .alert(
                alertTitle,
                isPresented: Binding(
                    get: { store.activeDialog != nil },
                    set: { presented in
                        if !presented {
                            cancelCurrentDialogIfNeeded()
                        }
                    }
                ),
                actions: {
                    dialogActions
                },
                message: {
                    Text(alertMessage)
                }
            )
            .onChange(of: store.activeDialog?.id) { _, _ in
                if case .jsPrompt(_, _, _, let defaultText, _) = store.activeDialog {
                    promptInputText = defaultText
                } else if case .httpAuth = store.activeDialog {
                    authUsername = ""
                    authPassword = ""
                }
            }
    }

    private var alertTitle: String {
        switch store.activeDialog {
        case .jsAlert(_, let host, _, _): return host
        case .jsConfirm(_, let host, _, _): return host
        case .jsPrompt(_, let host, _, _, _): return host
        case .httpAuth(_, let host, _, _): return "Sign in to \(host)"
        case nil: return ""
        }
    }

    private var alertMessage: String {
        switch store.activeDialog {
        case .jsAlert(_, _, let message, _): return message
        case .jsConfirm(_, _, let message, _): return message
        case .jsPrompt(_, _, let prompt, _, _): return prompt
        case .httpAuth(_, _, let realm, _): return realm
        case nil: return ""
        }
    }

    @ViewBuilder
    private var dialogActions: some View {
        switch store.activeDialog {
        case .jsAlert(_, _, _, let onDismiss):
            Button("OK") {
                store.activeDialog = nil
                onDismiss()
            }
        case .jsConfirm(_, _, _, let onDecision):
            Button("OK") {
                store.activeDialog = nil
                onDecision(true)
            }
            Button("Cancel", role: .cancel) {
                store.activeDialog = nil
                onDecision(false)
            }
        case .jsPrompt(_, _, _, _, let onSubmit):
            TextField("Response", text: $promptInputText)
            Button("OK") {
                let value = promptInputText
                store.activeDialog = nil
                onSubmit(value)
            }
            Button("Cancel", role: .cancel) {
                store.activeDialog = nil
                onSubmit(nil)
            }
        case .httpAuth(_, _, _, let onSubmit):
            TextField("Username", text: $authUsername)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("Password", text: $authPassword)
            Button("Sign In") {
                let u = authUsername
                let p = authPassword
                store.activeDialog = nil
                onSubmit(u, p)
            }
            Button("Cancel", role: .cancel) {
                store.activeDialog = nil
                onSubmit(nil, nil)
            }
        case nil:
            EmptyView()
        }
    }

    private func cancelCurrentDialogIfNeeded() {
        guard let current = store.activeDialog else { return }
        store.activeDialog = nil
        switch current {
        case .jsAlert(_, _, _, let onDismiss):
            onDismiss()
        case .jsConfirm(_, _, _, let onDecision):
            onDecision(false)
        case .jsPrompt(_, _, _, _, let onSubmit):
            onSubmit(nil)
        case .httpAuth(_, _, _, let onSubmit):
            onSubmit(nil, nil)
        }
    }
}
