import PrismCore
import SwiftUI
import UIKit

public struct FloatingOmniboxBar: View {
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

    public var body: some View {
        let tokens = themeEngine.tokens
        VStack(spacing: 10) {
            if !isTopMode && store.isOmniboxExpanded {
                searchEngineRibbon(tokens: tokens)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Glowing Accent-Bordered Omnibox Row (strictly NO SwiftUI Menu inside GlassEffectContainer)
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 9) {
                    if isTopMode && !store.isOmniboxExpanded {
                        backCircleButton(tokens: tokens)
                    }

                    addressCapsule(tokens: tokens)

                    if store.isOmniboxExpanded {
                        Button("Cancel") {
                            hapticCounter += 1
                            isAddressFieldFocused = false
                            withAnimation(.bouncy(duration: 0.30)) {
                                store.isOmniboxExpanded = false
                                store.omniboxText = store.activeTab.urlString
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tokens.primaryText)
                        .padding(.horizontal, 14)
                        .frame(minWidth: 44, minHeight: 50)
                        .prismGlassPill(interactive: true)
                        .buttonStyle(.borderless)
                        .glassEffectID("rightChromeButton", in: omniboxNamespace)
                    } else if isTopMode {
                        tabsCircleButton(tokens: tokens)
                    }
                }
            }

            // 5-Button Circular Glass Navigation Dock (bottom-bar mode, hidden when omnibox is expanded)
            if !isTopMode && !store.isOmniboxExpanded {
                bottomNavigationDock(tokens: tokens)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if isTopMode && store.isOmniboxExpanded {
                searchEngineRibbon(tokens: tokens)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, isTopMode ? 6 : 2)
        .padding(.bottom, isTopMode ? 0 : 8)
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

    // MARK: - Glowing Accent-Bordered Omnibox Capsule

    private func addressCapsule(tokens: PrismThemeTokens) -> some View {
        let isIncognito = store.activeTab.isIncognito
        let rimColor = isIncognito ? tokens.incognitoAccent : tokens.glowAccent
        let accentColor = isIncognito ? tokens.incognitoAccent : tokens.accent
        let isStartPage = store.activeTab.urlString.isEmpty

        return ZStack(alignment: .bottom) {
            HStack(spacing: 0) {
                if store.isOmniboxExpanded {
                    Image(systemName: "magnifyingglass")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .padding(.leading, 16)
                        .padding(.trailing, 8)

                    TextField(
                        "Search or enter web address...",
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
                                .font(.subheadline)
                                .foregroundStyle(tokens.secondaryText)
                                .frame(width: 44, height: 50)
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
                            .font(.body.weight(.semibold))
                            .foregroundStyle(tokens.primaryText)
                            .frame(width: 44, height: 50)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .padding(.trailing, 4)
                    .accessibilityLabel("Scan QR Code URL")
                } else {
                    // In Top-Bar mode, keep leading Menu button inside capsule since 5-button dock is bottom-only
                    if isTopMode {
                        Button {
                            hapticCounter += 1
                            store.presentSheet(.browserMenu)
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: "line.3.horizontal")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(tokens.primaryText)
                                    .frame(width: 44, height: 50)
                                    .contentShape(Rectangle())

                                if activeDownloadCount > 0 {
                                    Circle()
                                        .fill(tokens.accent)
                                        .frame(width: 7, height: 7)
                                        .shadow(color: tokens.glowAccent.opacity(0.8), radius: 3)
                                        .offset(x: -9, y: 12)
                                }
                            }
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Browser Menu")
                    }

                    // Left Icon: Accented Magnifying Glass on Start Page, or Security / Shield Button on live webpage
                    if isStartPage {
                        Image(systemName: isIncognito ? "eye.slash.fill" : "magnifyingglass")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(accentColor)
                            .shadow(color: rimColor.opacity(tokens.isLight ? 0.16 : 0.45), radius: 4)
                            .padding(.leading, isTopMode ? 2 : 16)
                            .padding(.trailing, 10)
                    } else {
                        Button {
                            hapticCounter += 1
                            store.presentSheet(.siteMenu)
                        } label: {
                            securityIndicatorIcon(tokens: tokens)
                                .frame(width: 44, height: 50)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .padding(.leading, isTopMode ? 0 : 4)
                        .accessibilityLabel("Site Security and Shield Controls")
                    }

                    // Center: Search Placeholder or Live Host
                    Button {
                        hapticCounter += 1
                        store.omniboxText = store.activeTab.urlString
                        withAnimation(.bouncy(duration: 0.30)) {
                            store.isOmniboxExpanded = true
                        }
                    } label: {
                        Text(isStartPage ? "Search or enter web address..." : store.activeTab.displayHost)
                            .font(isStartPage ? .subheadline.weight(.medium) : .subheadline.weight(.semibold))
                            .foregroundStyle(isStartPage ? tokens.secondaryText : tokens.primaryText)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 50, alignment: isStartPage && !isTopMode ? .leading : .center)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)

                    // Conditional Extensions Plain Button (NEVER a Menu inside GlassEffectContainer)
                    if !isStartPage && store.activeExtensionCount > 0 {
                        Button {
                            hapticCounter += 1
                            store.presentSheet(.extensionsManager)
                        } label: {
                            Image(systemName: "puzzlepiece.extension.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(tokens.accent)
                                .frame(width: 44, height: 50)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Extensions on This Site (\(store.activeExtensionCount))")
                    }

                    // Right Action: QR Scanner on Start Page, or Reload / Stop on live webpage
                    if isStartPage {
                        Button {
                            hapticCounter += 1
                            store.presentSheet(.qrScanner)
                        } label: {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(tokens.secondaryText)
                                .frame(width: 44, height: 50)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .padding(.trailing, 4)
                        .accessibilityLabel("Scan QR Code URL")
                    } else {
                        Button {
                            hapticCounter += 1
                            store.reloadOrStop()
                        } label: {
                            Image(systemName: store.activeTab.isLoading ? "xmark" : "arrow.clockwise")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(tokens.primaryText)
                                .frame(width: 44, height: 50)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .padding(.trailing, 4)
                        .accessibilityLabel(store.activeTab.isLoading ? "Stop Loading" : "Reload")
                    }
                }
            }

            // Ultra-subtle loading progress hairline along bottom edge of capsule
            if !store.isOmniboxExpanded && store.activeTab.isLoading {
                GeometryReader { geo in
                    Capsule()
                        .fill(accentColor)
                        .frame(
                            width: max(18, geo.size.width * CGFloat(max(0.08, store.activeTab.estimatedProgress))),
                            height: 2.4
                        )
                        .shadow(color: rimColor.opacity(0.80), radius: 4)
                }
                .frame(height: 2.4)
                .padding(.horizontal, 18)
                .padding(.bottom, 1.5)
                .allowsHitTesting(false)
            }
        }
        .frame(minHeight: 50, maxHeight: 50)
        .frame(maxWidth: .infinity)
        .prismGlassPill()
        .overlay(
            Capsule()
                .strokeBorder(
                    rimColor.opacity(tokens.isLight ? 0.72 : 0.92),
                    lineWidth: 1.4
                )
        )
        .shadow(
            color: rimColor.opacity(tokens.isLight ? 0.20 : 0.45),
            radius: 12,
            y: 4
        )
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
                        horizontalSwipeOffset = max(-18, min(18, dx * 0.18))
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
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        horizontalSwipeOffset = 0
                    }
                }
        )
    }

    // MARK: - 5-Button Circular Glass Navigation Dock

    private func bottomNavigationDock(tokens: PrismThemeTokens) -> some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 0) {
                backCircleButton(tokens: tokens)
                Spacer(minLength: 8)
                forwardCircleButton(tokens: tokens)
                Spacer(minLength: 8)
                centerMenuCircleButton(tokens: tokens)
                Spacer(minLength: 8)
                tabsCircleButton(tokens: tokens)
                Spacer(minLength: 8)
                homeCircleButton(tokens: tokens)
            }
            .padding(.horizontal, 6)
        }
    }

    // 1. Back (long-press for tab history)
    private func backCircleButton(tokens: PrismThemeTokens) -> some View {
        let isEnabled = store.activeTab.canGoBack || store.activeTab.canGoForward
        return Image(systemName: "chevron.left")
            .font(.body.weight(.semibold))
            .foregroundStyle(tokens.primaryText)
            .opacity(store.activeTab.canGoBack ? 0.95 : 0.36)
            .prismGlassCircleButton(size: 44)
            .contentShape(Circle())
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
            .glassEffectID("dockBackButton", in: omniboxNamespace)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Back")
            .accessibilityHint("Long press for tab history")
    }

    // 2. Forward (long-press for tab history)
    private func forwardCircleButton(tokens: PrismThemeTokens) -> some View {
        let isEnabled = store.activeTab.canGoBack || store.activeTab.canGoForward
        return Image(systemName: "chevron.right")
            .font(.body.weight(.semibold))
            .foregroundStyle(tokens.primaryText)
            .opacity(store.activeTab.canGoForward ? 0.95 : 0.36)
            .prismGlassCircleButton(size: 44)
            .contentShape(Circle())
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
            .glassEffectID("dockForwardButton", in: omniboxNamespace)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Forward")
            .accessibilityHint("Long press for tab history")
    }

    // 3. Center Prominent Glowing Menu Button (48×48)
    private func centerMenuCircleButton(tokens: PrismThemeTokens) -> some View {
        let rimColor = store.activeTab.isIncognito ? tokens.incognitoAccent : tokens.glowAccent
        let iconColor = store.activeTab.isIncognito ? tokens.incognitoAccent : tokens.accent
        return Button {
            hapticCounter += 1
            store.presentSheet(.browserMenu)
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "line.3.horizontal")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(iconColor)
                    .prismGlassCircleButton(size: 48, active: true)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                rimColor.opacity(tokens.isLight ? 0.80 : 0.96),
                                lineWidth: 1.7
                            )
                    )
                    .shadow(
                        color: rimColor.opacity(tokens.isLight ? 0.25 : 0.65),
                        radius: 10,
                        y: 2
                    )

                if activeDownloadCount > 0 {
                    Circle()
                        .fill(tokens.accent)
                        .frame(width: 9, height: 9)
                        .overlay(
                            Circle()
                                .strokeBorder(tokens.elevatedSurface, lineWidth: 1.5)
                        )
                        .shadow(color: tokens.glowAccent.opacity(0.85), radius: 4)
                        .offset(x: 1, y: -1)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .glassEffectID("dockMenuButton", in: omniboxNamespace)
        .accessibilityLabel("Browser Menu")
    }

    // 4. Tabs Button with Circular Accent Count Badge (long-press for quick actions)
    private func tabsCircleButton(tokens: PrismThemeTokens) -> some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: "square.on.square")
                .font(.body.weight(.semibold))
                .foregroundStyle(tokens.primaryText)
                .prismGlassCircleButton(size: 44)

            if store.tabs.count >= 1 {
                Text("\(min(store.tabs.count, 99))")
                    .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(tokens.accentText)
                    .frame(minWidth: 18, minHeight: 18)
                    .padding(.horizontal, store.tabs.count >= 10 ? 4 : 0)
                    .background(tokens.accent, in: Capsule())
                    .shadow(color: tokens.glowAccent.opacity(tokens.isLight ? 0.22 : 0.55), radius: 4)
                    .offset(x: 4, y: -4)
            }
        }
        .contentShape(Circle())
        .onTapGesture {
            hapticCounter += 1
            store.isTabGridPresented = true
        }
        .onLongPressGesture(minimumDuration: 0.42) {
            hapticCounter += 1
            showTabQuickActions = true
        }
        .glassEffectID("rightChromeButton", in: omniboxNamespace)
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Tabs (\(store.tabs.count))")
        .accessibilityHint("Long press for quick tab actions")
    }

    // 5. Home Button (navigates to Start Page / Homepage)
    private func homeCircleButton(tokens: PrismThemeTokens) -> some View {
        Button {
            hapticCounter += 1
            store.navigateToHomepage()
        } label: {
            Image(systemName: "house.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(store.activeTab.urlString.isEmpty ? tokens.primaryText : tokens.primaryText.opacity(0.90))
                .prismGlassCircleButton(size: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .glassEffectID("dockHomeButton", in: omniboxNamespace)
        .accessibilityLabel("Home")
        .accessibilityHint("Go to Start Page or Homepage")
    }

    @ViewBuilder
    private func securityIndicatorIcon(tokens: PrismThemeTokens) -> some View {
        if store.activeTab.isIncognito {
            Image(systemName: "eye.slash.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(tokens.incognitoAccent)
        } else if !store.activeTab.hasOnlySecureContent {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(tokens.warning)
        } else if store.isActiveSiteAdBlockEnabled {
            Image(systemName: "lock.shield.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(tokens.accent)
        } else {
            Image(systemName: "lock.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(tokens.secondaryText)
        }
    }

    // MARK: - Search Engine Ribbon (Expanded Mode)

    private func searchEngineRibbon(tokens: PrismThemeTokens) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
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
                                .padding(.horizontal, 14)
                                .frame(minWidth: 44, minHeight: 44)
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
                                .padding(.horizontal, 14)
                                .frame(minWidth: 44, minHeight: 44)
                                .prismGlassPill(prominent: isSelected, interactive: true)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(.horizontal, 2)
            }
        }
    }
}
