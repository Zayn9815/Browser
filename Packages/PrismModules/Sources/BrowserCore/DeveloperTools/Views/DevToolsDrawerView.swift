import PrismCore
import SwiftUI

/// 5-Tab Mobile DevTools Drawer presented with `.presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.45)))`
/// so the user can interact with the live webpage (and tap-to-inspect elements) while the drawer is open.
public struct DevToolsDrawerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PrismThemeEngine.self) private var themeEngine

    private let sessionStore: DevToolsSessionStore
    @Binding private var settings: BrowserSettingsSnapshot
    private let onReloadPage: () -> Void

    public init(
        sessionStore: DevToolsSessionStore = .shared,
        settings: Binding<BrowserSettingsSnapshot>,
        onReloadPage: @escaping () -> Void = {}
    ) {
        self.sessionStore = sessionStore
        self._settings = settings
        self.onReloadPage = onReloadPage
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        @Bindable var store = sessionStore

        VStack(spacing: 0) {
            headerBar(tokens: tokens)
            tabPickerBar(tokens: tokens)

            Divider()
                .overlay(tokens.hairline)

            Group {
                switch store.activeTab {
                case .console:
                    DevToolsConsoleTabView(sessionStore: sessionStore)
                case .network:
                    DevToolsNetworkTabView(sessionStore: sessionStore)
                case .elements:
                    DevToolsElementsTabView(sessionStore: sessionStore)
                case .storage:
                    DevToolsStorageTabView(sessionStore: sessionStore)
                case .overrides:
                    DevToolsOverridesTabView(
                        sessionStore: sessionStore,
                        settings: $settings,
                        onReloadPage: onReloadPage
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(PrismThemeBackdropView())
        .preferredColorScheme(tokens.preferredColorScheme)
        .tint(tokens.accent)
        .presentationDetents([.fraction(0.45), .large])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.45)))
    }

    @ViewBuilder
    private func headerBar(tokens: PrismThemeTokens) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "wrench.and.screwdriver.fill")
                .font(.subheadline)
                .foregroundStyle(tokens.accent)

            VStack(alignment: .leading, spacing: 1) {
                Text("DevTools")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tokens.primaryText)

                if !sessionStore.currentPageURLString.isEmpty {
                    Text(sessionStore.currentPageURLString)
                        .font(.caption2.monospaced())
                        .foregroundStyle(tokens.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(tokens.secondaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close DevTools")
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func tabPickerBar(tokens: PrismThemeTokens) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(DevToolsTab.allCases) { tab in
                    let isSelected = sessionStore.activeTab == tab
                    Button {
                        sessionStore.activeTab = tab
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.systemImage)
                                .font(.caption2)
                            Text(tab.title)
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .foregroundStyle(isSelected ? tokens.accentText : tokens.secondaryText)
                        .background(
                            Capsule()
                                .fill(isSelected ? tokens.accent : tokens.elevatedSurface)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
    }
}
