import PrismCore
import SwiftUI
import UIKit

public struct FloatingOmniboxBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable private var store: BrowserStore
    @State private var themeEngine = PrismThemeEngine.shared
    @FocusState private var isAddressFieldFocused: Bool
    @Namespace private var omniboxNamespace

    @State private var hapticCounter = 0
    @State private var tabSwipeHapticCounter = 0
    @State private var horizontalSwipeOffset: CGFloat = 0
    @State private var showTabQuickActions = false
    @State private var hasClipboardString = false

    private let isTopMode: Bool
    private let activeDownloadCount: Int

    public init(store: BrowserStore, isTopMode: Bool = false, activeDownloadCount: Int = 0) {
        self.store = store
        self.isTopMode = isTopMode
        self.activeDownloadCount = activeDownloadCount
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
        VStack(spacing: PrismChromeMetrics.spacingSM) {
            if !isTopMode && store.isOmniboxExpanded {
                searchEngineRibbon(tokens: tokens)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Primary Omnibox Row (strictly no SwiftUI Menu inside GlassEffectContainer)
            GlassEffectContainer(spacing: PrismChromeMetrics.spacingSM) {
                HStack(spacing: PrismChromeMetrics.spacingSM) {
                    if isTopMode && !store.isOmniboxExpanded {
                        backCircleButton(tokens: tokens)
                    }

                    addressCapsule(tokens: tokens)

                    if store.isOmniboxExpanded {
                        cancelExpandedButton(tokens: tokens)
                    } else if isTopMode {
                        tabsCircleButton(tokens: tokens)
                        menuCircleButton(tokens: tokens)
                    }
                }
            }

            // Essential 4-Button Liquid Glass Navigation Dock (bottom-bar mode, hidden while editing)
            if !isTopMode && !store.isOmniboxExpanded {
                bottomNavigationDock(tokens: tokens)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if isTopMode && store.isOmniboxExpanded {
                searchEngineRibbon(tokens: tokens)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, PrismChromeMetrics.spacingLG)
        .padding(.top, isTopMode ? PrismChromeMetrics.spacingSM : PrismChromeMetrics.spacingXS)
        .padding(.bottom, isTopMode ? 0 : PrismChromeMetrics.spacingSM)
        .sensoryFeedback(.impact(flexibility: .solid, intensity: 0.7), trigger: hapticCounter)
        .sensoryFeedback(.selection, trigger: tabSwipeHapticCounter)
        .confirmationDialog("Tab Actions", isPresented: $showTabQuickActions, titleVisibility: .hidden) {
            Button("New Tab") {
                hapticCounter += 1
                store.createTab(url: nil, isIncognito: false, activate: true)
            }
            Button("New Private Tab") {
                hapticCounter += 1
                store.createTab(url: nil, isIncognito: true, activate: true)
            }
            Button("Close Current Tab", role: .destructive) {
                hapticCounter += 1
                store.closeTab(store.activeTabID)
            }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: store.isOmniboxExpanded) { _, expanded in
            isAddressFieldFocused = expanded
            if expanded {
                horizontalSwipeOffset = 0
                hasClipboardString = UIPasteboard.general.hasStrings
                if !store.omniboxText.isEmpty {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(60))
                        guard store.isOmniboxExpanded else { return }
                        UIApplication.shared.sendAction(
                            #selector(UIResponder.selectAll(_:)),
                            to: nil,
                            from: nil,
                            for: nil
                        )
                    }
                }
            } else {
                hasClipboardString = false
            }
        }
    }

    // MARK: - Native Liquid Glass Omnibox Capsule

    private func addressCapsule(tokens: PrismThemeTokens) -> some View {
        let isIncognito = store.activeTab.isIncognito
        let accentColor = isIncognito ? tokens.incognitoAccent : tokens.accent
        let isStartPage = isActiveTabStartPage

        return ZStack(alignment: .bottom) {
            HStack(spacing: 0) {
                if store.isOmniboxExpanded {
                    Image(systemName: "magnifyingglass")
                        .font(PrismChromeMetrics.pillIconFont)
                        .foregroundStyle(accentColor)
                        .padding(.leading, PrismChromeMetrics.spacingLG)
                        .padding(.trailing, PrismChromeMetrics.spacingSM)
                        .accessibilityHidden(true)

                    TextField(
                        "Search or enter website",
                        text: $store.omniboxText
                    )
                    .focused($isAddressFieldFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.webSearch)
                    .submitLabel(.go)
                    .foregroundStyle(tokens.primaryText)
                    .onSubmit {
                        hapticCounter += 1
                        isAddressFieldFocused = false
                        store.navigate(toInput: store.omniboxText)
                    }

                    if !store.omniboxText.isEmpty {
                        Button {
                            hapticCounter += 1
                            store.omniboxText = ""
                            isAddressFieldFocused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(PrismChromeMetrics.pillIconFont)
                                .foregroundStyle(tokens.secondaryText)
                                .frame(
                                    width: PrismChromeMetrics.minTapTarget,
                                    height: PrismChromeMetrics.omniboxHeight
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Clear Address")
                    }

                    Button {
                        hapticCounter += 1
                        isAddressFieldFocused = false
                        store.presentSheet(.qrScanner)
                    } label: {
                        Image(systemName: "qrcode.viewfinder")
                            .font(PrismChromeMetrics.pillIconFont)
                            .foregroundStyle(tokens.primaryText)
                            .frame(
                                width: PrismChromeMetrics.minTapTarget,
                                height: PrismChromeMetrics.omniboxHeight
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .padding(.trailing, PrismChromeMetrics.spacingXS)
                    .accessibilityLabel("Scan QR Code URL")
                } else {
                    // Leading: Shield & Site Controls on live pages; subtle search/private glyph on Start Page
                    if isStartPage {
                        Image(systemName: isIncognito ? "eye.slash.fill" : "magnifyingglass")
                            .font(PrismChromeMetrics.pillIconFont)
                            .foregroundStyle(isIncognito ? tokens.incognitoAccent : tokens.secondaryText)
                            .padding(.leading, PrismChromeMetrics.spacingLG)
                            .padding(.trailing, PrismChromeMetrics.spacingSM)
                            .accessibilityHidden(true)
                    } else {
                        Button {
                            hapticCounter += 1
                            store.presentSheet(.siteMenu)
                        } label: {
                            securityIndicatorIcon(tokens: tokens)
                                .frame(
                                    width: PrismChromeMetrics.minTapTarget,
                                    height: PrismChromeMetrics.omniboxHeight
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .padding(.leading, PrismChromeMetrics.spacingXS)
                        .accessibilityLabel("Site Security and Shield Controls")
                    }

                    // Center: URL / Search Trigger
                    Button {
                        hapticCounter += 1
                        store.omniboxText = isStartPage ? "" : store.activeTab.urlString
                        withAnimation(chromeAnimation) {
                            store.isOmniboxExpanded = true
                        }
                    } label: {
                        Text(isStartPage ? "Search or enter website" : store.activeTab.displayHost)
                            .font(isStartPage ? .subheadline.weight(.medium) : .subheadline.weight(.semibold))
                            .foregroundStyle(isStartPage ? tokens.secondaryText : tokens.primaryText)
                            .lineLimit(1)
                            .frame(
                                maxWidth: .infinity,
                                minHeight: PrismChromeMetrics.omniboxHeight,
                                alignment: isStartPage ? .leading : .center
                            )
                            .padding(.trailing, isStartPage ? PrismChromeMetrics.spacingLG : 0)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(
                        isStartPage
                            ? "Search or enter website"
                            : "Address: \(store.activeTab.displayHost)"
                    )
                    .accessibilityHint("Double tap to edit address or search")

                    // Trailing: Reload / Stop on live pages (secondary tools live in Shield & Browser Menu sheets)
                    if !isStartPage {
                        Button {
                            hapticCounter += 1
                            store.reloadOrStop()
                        } label: {
                            Image(systemName: store.activeTab.isLoading ? "xmark" : "arrow.clockwise")
                                .font(PrismChromeMetrics.pillIconFont)
                                .foregroundStyle(tokens.primaryText)
                                .frame(
                                    width: PrismChromeMetrics.minTapTarget,
                                    height: PrismChromeMetrics.omniboxHeight
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .padding(.trailing, PrismChromeMetrics.spacingXS)
                        .accessibilityLabel(store.activeTab.isLoading ? "Stop Loading" : "Reload")
                    }
                }
            }

            // GPU-scaled loading progress hairline inset concentrically inside the bottom edge
            if !store.isOmniboxExpanded && !isStartPage && store.activeTab.isLoading {
                Capsule()
                    .fill(accentColor)
                    .frame(maxWidth: .infinity)
                    .frame(height: 2)
                    .scaleEffect(
                        x: CGFloat(max(0.06, min(1.0, store.activeTab.estimatedProgress))),
                        y: 1,
                        anchor: .leading
                    )
                    .padding(.horizontal, PrismChromeMetrics.spacingXL)
                    .padding(.bottom, 2)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: PrismChromeMetrics.omniboxHeight)
        .frame(maxWidth: .infinity)
        .prismGlassPill(accentBorder: isIncognito ? tokens.incognitoAccent : nil)
        .glassEffectID("addressCapsule", in: omniboxNamespace)
        .offset(x: horizontalSwipeOffset)
        .highPriorityGesture(
            DragGesture(minimumDistance: 20, coordinateSpace: .global)
                .onChanged { value in
                    guard !store.isOmniboxExpanded else { return }
                    let dx = value.translation.width
                    let dy = value.translation.height
                    guard abs(dx) > abs(dy) * 1.35 else { return }
                    let delta = dx < 0 ? 1 : -1
                    if store.canSelectAdjacentTab(delta: delta) {
                        horizontalSwipeOffset = max(-52, min(52, dx * 0.55))
                    } else {
                        horizontalSwipeOffset = max(-16, min(16, dx * 0.18))
                    }
                }
                .onEnded { value in
                    guard !store.isOmniboxExpanded else {
                        horizontalSwipeOffset = 0
                        return
                    }
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if abs(dx) > abs(dy) * 1.35 && abs(dx) >= 48 {
                        let delta = dx < 0 ? 1 : -1
                        if store.selectAdjacentTab(delta: delta) {
                            tabSwipeHapticCounter += 1
                        }
                    }
                    withAnimation(chromeAnimation) {
                        horizontalSwipeOffset = 0
                    }
                }
        )
    }

    private func cancelExpandedButton(tokens: PrismThemeTokens) -> some View {
        Button {
            hapticCounter += 1
            isAddressFieldFocused = false
            withAnimation(chromeAnimation) {
                store.isOmniboxExpanded = false
                store.omniboxText = isActiveTabStartPage ? "" : store.activeTab.urlString
            }
        } label: {
            Text("Cancel")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tokens.primaryText)
                .padding(.horizontal, PrismChromeMetrics.spacingLG)
                .frame(
                    minWidth: PrismChromeMetrics.minTapTarget,
                    minHeight: PrismChromeMetrics.omniboxHeight
                )
                .prismGlassPill(interactive: true)
                .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .glassEffectID("rightChromeButton", in: omniboxNamespace)
    }

    // MARK: - Essential 4-Button Liquid Glass Navigation Dock

    private func bottomNavigationDock(tokens: PrismThemeTokens) -> some View {
        GlassEffectContainer(spacing: PrismChromeMetrics.spacingMD) {
            HStack(spacing: 0) {
                backCircleButton(tokens: tokens)
                Spacer(minLength: PrismChromeMetrics.spacingSM)
                forwardCircleButton(tokens: tokens)
                Spacer(minLength: PrismChromeMetrics.spacingSM)
                tabsCircleButton(tokens: tokens)
                Spacer(minLength: PrismChromeMetrics.spacingSM)
                menuCircleButton(tokens: tokens)
            }
            .padding(.horizontal, PrismChromeMetrics.spacingXS)
        }
    }

    // 1. Back (long-press for tab history)
    private func backCircleButton(tokens: PrismThemeTokens) -> some View {
        let isEnabled = store.activeTab.canGoBack || store.activeTab.canGoForward
        return Image(systemName: "chevron.left")
            .font(PrismChromeMetrics.chromeIconFont)
            .foregroundStyle(tokens.primaryText)
            .opacity(store.activeTab.canGoBack ? 0.96 : 0.34)
            .prismGlassCircleButton(size: PrismChromeMetrics.minTapTarget)
            .glassEffectID("dockBackButton", in: omniboxNamespace)
            .onTapGesture {
                guard store.activeTab.canGoBack else { return }
                hapticCounter += 1
                store.goBack()
            }
            .onLongPressGesture(minimumDuration: 0.42) {
                guard store.activeTab.canGoBack || store.activeTab.canGoForward else { return }
                hapticCounter += 1
                store.presentSheet(.tabHistory)
            }
            .allowsHitTesting(isEnabled)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Back")
            .accessibilityHint("Long press for tab history")
    }

    // 2. Forward (long-press for tab history)
    private func forwardCircleButton(tokens: PrismThemeTokens) -> some View {
        let isEnabled = store.activeTab.canGoBack || store.activeTab.canGoForward
        return Image(systemName: "chevron.right")
            .font(PrismChromeMetrics.chromeIconFont)
            .foregroundStyle(tokens.primaryText)
            .opacity(store.activeTab.canGoForward ? 0.96 : 0.34)
            .prismGlassCircleButton(size: PrismChromeMetrics.minTapTarget)
            .glassEffectID("dockForwardButton", in: omniboxNamespace)
            .onTapGesture {
                guard store.activeTab.canGoForward else { return }
                hapticCounter += 1
                store.goForward()
            }
            .onLongPressGesture(minimumDuration: 0.42) {
                guard store.activeTab.canGoBack || store.activeTab.canGoForward else { return }
                hapticCounter += 1
                store.presentSheet(.tabHistory)
            }
            .allowsHitTesting(isEnabled)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Forward")
            .accessibilityHint("Long press for tab history")
    }

    // 3. Tabs (with monospaced count badge; long-press for quick tab actions)
    private func tabsCircleButton(tokens: PrismThemeTokens) -> some View {
        let tabCount = store.tabs.count
        let badgeText = tabCount > 99 ? "99+" : "\(tabCount)"

        return Image(systemName: "square.on.square")
            .font(PrismChromeMetrics.chromeIconFont)
            .foregroundStyle(tokens.primaryText)
            .prismGlassCircleButton(size: PrismChromeMetrics.minTapTarget)
            .glassEffectID("dockTabsButton", in: omniboxNamespace)
            .onTapGesture {
                hapticCounter += 1
                store.isTabGridPresented = true
            }
            .onLongPressGesture(minimumDuration: 0.42) {
                hapticCounter += 1
                showTabQuickActions = true
            }
            .overlay(alignment: .topTrailing) {
                if tabCount >= 1 {
                    Text(badgeText)
                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(tokens.accentText)
                        .padding(.horizontal, tabCount >= 10 ? 4 : 0)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(tokens.accent, in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(tokens.canvasBackground, lineWidth: 1.5)
                        )
                        .offset(x: 2, y: -2)
                        .zIndex(10)
                        .allowsHitTesting(false)
                }
            }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Tabs (\(tabCount))")
            .accessibilityHint("Long press for quick tab actions")
    }

    // 4. Browser Menu (clean Safari-style ellipsis with subtle active-download indicator)
    private func menuCircleButton(tokens: PrismThemeTokens) -> some View {
        let isIncognito = store.activeTab.isIncognito
        return Button {
            hapticCounter += 1
            store.presentSheet(.browserMenu)
        } label: {
            Image(systemName: "ellipsis")
                .font(PrismChromeMetrics.chromeIconFont)
                .foregroundStyle(isIncognito ? tokens.incognitoAccent : tokens.primaryText)
                .prismGlassCircleButton(size: PrismChromeMetrics.minTapTarget)
                .glassEffectID("rightChromeButton", in: omniboxNamespace)
        }
        .buttonStyle(.borderless)
        .overlay(alignment: .topTrailing) {
            if activeDownloadCount > 0 {
                Circle()
                    .fill(tokens.accent)
                    .frame(width: 8, height: 8)
                    .overlay(
                        Circle()
                            .strokeBorder(tokens.canvasBackground, lineWidth: 1.5)
                    )
                    .offset(x: 0, y: 0)
                    .zIndex(10)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityLabel(
            activeDownloadCount > 0
                ? "Browser Menu (\(activeDownloadCount) active downloads)"
                : "Browser Menu"
        )
    }

    @ViewBuilder
    private func securityIndicatorIcon(tokens: PrismThemeTokens) -> some View {
        if store.activeTab.isIncognito {
            Image(systemName: "eye.slash.fill")
                .font(PrismChromeMetrics.pillIconFont)
                .foregroundStyle(tokens.incognitoAccent)
        } else if !store.activeTab.hasOnlySecureContent {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(PrismChromeMetrics.pillIconFont)
                .foregroundStyle(tokens.warning)
        } else if store.isActiveSiteAdBlockEnabled {
            Image(systemName: "lock.shield.fill")
                .font(PrismChromeMetrics.pillIconFont)
                .foregroundStyle(tokens.accent)
        } else {
            Image(systemName: "lock.fill")
                .font(PrismChromeMetrics.pillIconFont)
                .foregroundStyle(tokens.secondaryText)
        }
    }

    // MARK: - Search Engine Ribbon (Expanded Mode)

    private func searchEngineRibbon(tokens: PrismThemeTokens) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: PrismChromeMetrics.spacingSM) {
                HStack(spacing: PrismChromeMetrics.spacingSM) {
                    if hasClipboardString {
                        Button {
                            hapticCounter += 1
                            if let pasteString = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                               !pasteString.isEmpty {
                                isAddressFieldFocused = false
                                store.navigate(toInput: pasteString)
                            }
                        } label: {
                            Label("Paste & Go", systemImage: "doc.on.clipboard")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(tokens.accentText)
                                .padding(.horizontal, PrismChromeMetrics.spacingLG)
                                .frame(
                                    minWidth: PrismChromeMetrics.minTapTarget,
                                    minHeight: PrismChromeMetrics.minTapTarget
                                )
                                .prismGlassPill(prominent: true, interactive: true)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.borderless)
                    }

                    ForEach(SearchEngineOption.allCases) { engine in
                        let isSelected = store.selectedSearchEngine == engine
                        Button {
                            hapticCounter += 1
                            store.selectSearchEngine(engine)
                        } label: {
                            Text(engine.displayName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isSelected ? tokens.accentText : tokens.primaryText)
                                .padding(.horizontal, PrismChromeMetrics.spacingLG)
                                .frame(
                                    minWidth: PrismChromeMetrics.minTapTarget,
                                    minHeight: PrismChromeMetrics.minTapTarget
                                )
                                .prismGlassPill(prominent: isSelected, interactive: true)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
    }
}
