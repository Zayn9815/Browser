import PrismCore
import SwiftUI
import UIKit
import VaultManager

public struct TabGridSwitcherView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable private var store: BrowserStore
    @State private var themeEngine = PrismThemeEngine.shared
    @State private var showPrivateSection = false
    @State private var hapticCounter = 0
    @State private var snapshotRevision = 0
    @State private var showCloseAllConfirm = false
    @State private var showBurnConfirm = false

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
    ]

    public init(store: BrowserStore) {
        self.store = store
        self._showPrivateSection = State(initialValue: store.activeTab.isIncognito)
    }

    private var displayedTabs: [BrowserTabState] {
        showPrivateSection ? store.incognitoTabs : store.normalTabs
    }

    private func isStartPageTab(_ tab: BrowserTabState) -> Bool {
        let trimmed = tab.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed.lowercased().hasPrefix("about:blank")
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        ZStack(alignment: .bottom) {
            PrismThemeBackdropView()

            VStack(spacing: 0) {
                headerBar(tokens: tokens)

                if showPrivateSection && !store.authService.isPrivateUnlocked {
                    VaultLockOverlayView(
                        authService: store.authService,
                        title: "Private Incognito Locked",
                        subtitle: "Use Face ID, Touch ID, or your Vault PIN to view Private Tabs."
                    )
                } else {
                    ScrollView {
                        if displayedTabs.isEmpty {
                            ContentUnavailableView(
                                showPrivateSection ? "No Private Tabs" : "No Open Tabs",
                                systemImage: showPrivateSection ? "eye.slash.fill" : "square.on.square",
                                description: Text(showPrivateSection
                                    ? "Tap + below to start an ephemeral Private session with non-persistent storage."
                                    : "Tap + below to open a new browser tab.")
                            )
                            .foregroundStyle(tokens.primaryText)
                            .padding(.top, 72)
                        } else {
                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(displayedTabs) { tab in
                                    TabGridCardView(
                                        tab: tab,
                                        isSelected: tab.id == store.activeTabID,
                                        snapshotRevision: snapshotRevision,
                                        tokens: tokens,
                                        loadThumbnail: {
                                            await store.webViewPool.loadSnapshotImageAsync(
                                                for: tab.id,
                                                isIncognito: tab.isIncognito
                                            )
                                        },
                                        onSelect: {
                                            hapticCounter += 1
                                            store.selectTab(tab.id)
                                            dismiss()
                                        },
                                        onClose: {
                                            hapticCounter += 1
                                            withAnimation(.snappy) {
                                                store.closeTab(tab.id)
                                            }
                                        }
                                    )
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 10)
                            .padding(.bottom, 108)
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }

            bottomGlassToolbar(tokens: tokens)
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
        }
        .preferredColorScheme(tokens.preferredColorScheme)
        .tint(tokens.accent)
        .sensoryFeedback(.impact(flexibility: .solid, intensity: 0.7), trigger: hapticCounter)
        .confirmationDialog(
            "Close all normal tabs?",
            isPresented: $showCloseAllConfirm,
            titleVisibility: .visible
        ) {
            Button("Close All Tabs", role: .destructive) {
                hapticCounter += 1
                withAnimation(.snappy) {
                    store.closeAllNormalTabs()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Burn all Private tabs and erase ephemeral data?",
            isPresented: $showBurnConfirm,
            titleVisibility: .visible
        ) {
            Button("Burn All Private Tabs", role: .destructive) {
                hapticCounter += 1
                withAnimation(.snappy) {
                    store.closeAllIncognitoTabs()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .task {
            // Skip capturing a WKWebView snapshot for Start Page tabs so we never save a blank white rectangle.
            guard !isStartPageTab(store.activeTab) else { return }
            _ = await store.webViewPool.captureSnapshotAndState(
                for: store.activeTabID,
                isIncognito: store.activeTab.isIncognito
            )
            snapshotRevision += 1
        }
    }

    private func headerBar(tokens: PrismThemeTokens) -> some View {
        HStack {
            Text(showPrivateSection ? "Private Tabs (\(store.incognitoTabs.count))" : "Tabs (\(store.normalTabs.count))")
                .font(.headline.weight(.bold))
                .foregroundStyle(tokens.primaryText)

            Spacer()

            if showPrivateSection && !store.incognitoTabs.isEmpty && store.authService.isPrivateUnlocked {
                Button {
                    hapticCounter += 1
                    showBurnConfirm = true
                } label: {
                    Label("Burn", systemImage: "flame.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .background(tokens.destructive, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.borderless)
            } else if !showPrivateSection && !store.normalTabs.isEmpty {
                Button {
                    hapticCounter += 1
                    showCloseAllConfirm = true
                } label: {
                    Text("Close All")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tokens.destructive)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .prismGlassPill(interactive: true)
                        .contentShape(Capsule())
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private func bottomGlassToolbar(tokens: PrismThemeTokens) -> some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    hapticCounter += 1
                    store.createTab(url: nil, isIncognito: showPrivateSection, activate: true)
                    dismiss()
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.bold))
                        .foregroundStyle(tokens.accentText)
                        .prismGlassCircleButton(size: 46, prominent: true)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(showPrivateSection ? "New Private Tab" : "New Tab")

                HStack(spacing: 4) {
                    Button {
                        hapticCounter += 1
                        withAnimation(.snappy) { showPrivateSection = false }
                    } label: {
                        Text("Tabs")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(!showPrivateSection ? tokens.accentText : tokens.primaryText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(!showPrivateSection ? tokens.accent : Color.clear, in: Capsule())
                    }
                    .buttonStyle(.borderless)

                    Button {
                        hapticCounter += 1
                        withAnimation(.snappy) { showPrivateSection = true }
                    } label: {
                        Label("Private", systemImage: "eye.slash.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(showPrivateSection ? .white : tokens.primaryText)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(showPrivateSection ? tokens.incognitoAccent : Color.clear, in: Capsule())
                    }
                    .buttonStyle(.borderless)
                }
                .padding(4)
                .prismGlassPill()

                Spacer()

                Button {
                    hapticCounter += 1
                    dismiss()
                } label: {
                    Text("Done")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tokens.primaryText)
                        .padding(.horizontal, 16)
                        .frame(height: 46)
                        .prismGlassPill(interactive: true)
                }
                .buttonStyle(.borderless)
            }
        }
    }
}

private struct TabGridCardView: View {
    let tab: BrowserTabState
    let isSelected: Bool
    let snapshotRevision: Int
    let tokens: PrismThemeTokens
    let loadThumbnail: @Sendable () async -> UIImage?
    let onSelect: () -> Void
    let onClose: () -> Void

    @State private var thumbnail: UIImage?
    @State private var swipeOffsetX: CGFloat = 0

    private var isStartPage: Bool {
        let trimmed = tab.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed.lowercased().hasPrefix("about:blank")
    }

    private var headerIconName: String {
        if tab.isIncognito {
            return "eye.slash.fill"
        }
        return isStartPage ? "house.fill" : "globe"
    }

    private var headerTitle: String {
        if isStartPage {
            return tab.isIncognito ? "Private Start Page" : "Start Page"
        }
        return tab.title.isEmpty ? tab.displayHost : tab.title
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let previewShape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: headerIconName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tab.isIncognito ? tokens.incognitoAccent : tokens.accent)

                Text(headerTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tokens.primaryText)
                    .lineLimit(1)

                Spacer(minLength: 2)

                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(tokens.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Close Tab")
            }
            .padding(.leading, 10)
            .padding(.trailing, 0)

            Button(action: onSelect) {
                ZStack {
                    if isStartPage {
                        startPagePreview
                    } else if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    } else {
                        tokens.canvasMid.opacity(0.85)
                        VStack(spacing: 6) {
                            Image(systemName: "safari")
                                .font(.title2)
                                .foregroundStyle(tokens.accent.opacity(0.85))
                            Text(tab.displayHost)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(tokens.secondaryText)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                        }
                    }
                }
                .frame(height: 184)
                .frame(maxWidth: .infinity)
                .clipShape(previewShape)
                .padding([.horizontal, .bottom], 6)
            }
            .buttonStyle(.plain)
        }
        .background(cardShape.fill(tokens.cardSurface))
        .overlay(
            cardShape
                .strokeBorder(
                    isSelected ? (tab.isIncognito ? tokens.incognitoAccent : tokens.accent) : tokens.glassStroke,
                    lineWidth: isSelected ? 2 : 1
                )
        )
        .offset(x: swipeOffsetX)
        .opacity(max(0.25, 1.0 - Double(abs(swipeOffsetX)) / 220.0))
        .simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onChanged { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    guard abs(dx) > abs(dy) * 1.3 else { return }
                    swipeOffsetX = dx
                }
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if abs(dx) > abs(dy) * 1.3 && abs(dx) >= 95 {
                        withAnimation(.snappy(duration: 0.2)) {
                            swipeOffsetX = dx < 0 ? -280 : 280
                        }
                        onClose()
                    } else {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            swipeOffsetX = 0
                        }
                    }
                }
        )
        .task(id: "\(tab.id.uuidString)-\(snapshotRevision)-\(isStartPage)") {
            guard !isStartPage else {
                thumbnail = nil
                return
            }
            thumbnail = await loadThumbnail()
        }
    }

    private var startPagePreview: some View {
        let accentColor = tab.isIncognito ? tokens.incognitoAccent : tokens.accent
        return ZStack {
            LinearGradient(
                colors: [tokens.canvasTop, tokens.canvasMid, tokens.canvasGlow],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 10) {
                if tab.isIncognito {
                    ZStack {
                        Circle()
                            .fill(tokens.incognitoAccent.opacity(0.20))
                            .frame(width: 34, height: 34)
                        Image(systemName: "eye.slash.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(tokens.incognitoAccent)
                    }
                    .overlay(
                        Circle()
                            .strokeBorder(tokens.incognitoAccent.opacity(0.6), lineWidth: 1)
                    )
                } else {
                    PrismLogoEmblemView(size: 32)
                }

                Text(tab.isIncognito ? "PrismPrivate" : "PrismDM")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tokens.primaryText)

                // Lightweight themed Favorites grid silhouette
                HStack(spacing: 8) {
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(tokens.elevatedSurface.opacity(0.75))
                            .frame(width: 22, height: 22)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(accentColor.opacity(0.28), lineWidth: 0.75)
                            )
                    }
                }
                .padding(.top, 2)
            }
            .padding(12)
        }
    }
}
