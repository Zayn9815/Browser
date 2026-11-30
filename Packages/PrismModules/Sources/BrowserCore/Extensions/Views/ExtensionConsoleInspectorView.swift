import PrismCore
import SwiftUI

/// Displays per-extension `console.*`, `window.onerror`, and `unhandledrejection` logs.
public struct ExtensionConsoleInspectorView: View {
    @Environment(PrismThemeEngine.self) private var themeEngine
    @Environment(\.dismiss) private var dismiss

    private let inspectorStore: ExtensionInspectorStore
    private let extensionID: String?
    private let extensionName: String

    public init(
        inspectorStore: ExtensionInspectorStore = .shared,
        extensionID: String? = nil,
        extensionName: String = "All Extensions"
    ) {
        self.inspectorStore = inspectorStore
        self.extensionID = extensionID
        self.extensionName = extensionName
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        let entries = inspectorStore.entries(for: extensionID)

        NavigationStack {
            VStack(spacing: 0) {
                filterBar(tokens: tokens)

                if entries.isEmpty {
                    ContentUnavailableView(
                        "No Extension Logs",
                        systemImage: "terminal",
                        description: Text("Console output and uncaught errors from \(extensionName) will appear here.")
                    )
                } else {
                    List(entries) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(entry.level.badgeLabel)
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(levelColor(entry.level, tokens: tokens).opacity(0.22), in: Capsule())
                                    .foregroundStyle(levelColor(entry.level, tokens: tokens))

                                if extensionID == nil {
                                    Text(entry.extensionName)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(tokens.secondaryText)
                                }

                                Spacer()

                                Text(entry.timestamp, format: .dateTime.hour().minute().second())
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(tokens.tertiaryText)
                            }

                            Text(entry.message)
                                .font(.caption.monospaced())
                                .foregroundStyle(tokens.primaryText)
                                .textSelection(.enabled)

                            if let stack = entry.stackTrace, !stack.isEmpty {
                                Text(stack)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(tokens.destructive.opacity(0.9))
                                    .lineLimit(4)
                            }
                        }
                        .listRowBackground(tokens.plainCellSurface)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("\(extensionName) Console")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Clear", role: .destructive) {
                        inspectorStore.clear(extensionID: extensionID)
                    }
                    .disabled(entries.isEmpty)
                }
            }
            .prismThemedScrollChrome()
        }
    }

    @ViewBuilder
    private func filterBar(tokens: PrismThemeTokens) -> some View {
        @Bindable var store = inspectorStore
        VStack(spacing: 8) {
            TextField("Filter console output...", text: $store.searchQuery)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    levelChip(title: "All", level: nil, tokens: tokens)
                    ForEach(ExtensionConsoleLevel.allCases) { level in
                        levelChip(title: level.badgeLabel, level: level, tokens: tokens)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(tokens.elevatedSurface.opacity(0.75))
    }

    @ViewBuilder
    private func levelChip(title: String, level: ExtensionConsoleLevel?, tokens: PrismThemeTokens) -> some View {
        let isSelected = inspectorStore.selectedLevelFilter == level
        Button {
            inspectorStore.selectedLevelFilter = level
        } label: {
            Text(title)
                .font(.caption2.bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(isSelected ? tokens.accentText : tokens.secondaryText)
                .background(Capsule().fill(isSelected ? tokens.accent : tokens.cardSurface))
        }
        .buttonStyle(.plain)
    }

    private func levelColor(_ level: ExtensionConsoleLevel, tokens: PrismThemeTokens) -> Color {
        switch level {
        case .error: return tokens.destructive
        case .warn: return tokens.warning
        case .info: return tokens.secondaryAccent
        case .debug: return tokens.tertiaryText
        case .log: return tokens.success
        }
    }
}
