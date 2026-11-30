import PrismCore
import SwiftUI

public struct DevToolsConsoleTabView: View {
    @Environment(PrismThemeEngine.self) private var themeEngine

    private let sessionStore: DevToolsSessionStore
    @State private var replInput: String = ""
    @State private var isEvaluating: Bool = false

    public init(sessionStore: DevToolsSessionStore) {
        self.sessionStore = sessionStore
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        @Bindable var store = sessionStore

        let filtered = sessionStore.consoleEntries.filter { entry in
            if let level = sessionStore.consoleLevelFilter, entry.level != level {
                return false
            }
            let q = sessionStore.consoleFilterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !q.isEmpty {
                return entry.message.lowercased().contains(q)
            }
            return true
        }

        VStack(spacing: 0) {
            // Toolbar: Context Picker + Filter + Clear
            HStack(spacing: 8) {
                Picker("Context", selection: $store.selectedContext) {
                    Text(DevToolsExecutionContext.page.displayName)
                        .tag(DevToolsExecutionContext.page)
                    ForEach(sessionStore.availableExtensions, id: \.id) { ext in
                        let ctx = DevToolsExecutionContext.extensionWorld(id: ext.id, name: ext.name)
                        Text(ctx.displayName).tag(ctx)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(tokens.accent)

                TextField("Filter...", text: $store.consoleFilterText)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                Button {
                    sessionStore.clearConsole()
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(tokens.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear console")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            if filtered.isEmpty {
                Spacer()
                Text("No console output yet. Run JavaScript below.")
                    .font(.caption)
                    .foregroundStyle(tokens.secondaryText)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    List(filtered) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(entry.level.badgeLabel)
                                    .font(.caption2.bold().monospaced())
                                    .foregroundStyle(color(for: entry.level, tokens: tokens))
                                Text(entry.contextLabel)
                                    .font(.caption2)
                                    .foregroundStyle(tokens.tertiaryText)
                                Spacer()
                                Text(entry.timestamp, format: .dateTime.hour().minute().second())
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(tokens.tertiaryText)
                            }
                            Text(entry.message)
                                .font(.caption.monospaced())
                                .foregroundStyle(entry.isEvaluationError ? tokens.destructive : tokens.primaryText)
                                .textSelection(.enabled)
                        }
                        .id(entry.id)
                        .listRowBackground(tokens.plainCellSurface)
                    }
                    .listStyle(.plain)
                    .onChange(of: filtered.count) { _, _ in
                        if let last = filtered.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }

            // REPL Input Bar
            HStack(spacing: 8) {
                Text(">")
                    .font(.caption.bold().monospaced())
                    .foregroundStyle(tokens.accent)

                TextField("Evaluate JS in \(sessionStore.selectedContext.displayName)...", text: $replInput)
                    .font(.caption.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.send)
                    .onSubmit {
                        runREPL()
                    }

                Button {
                    runREPL()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title3)
                        .foregroundStyle(replInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? tokens.tertiaryText : tokens.accent)
                }
                .disabled(isEvaluating || replInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(tokens.elevatedSurface)
        }
    }

    private func runREPL() {
        let cmd = replInput
        guard !cmd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        replInput = ""
        isEvaluating = true
        Task {
            await sessionStore.evaluateJavaScript(cmd)
            isEvaluating = false
        }
    }

    private func color(for level: DevToolsConsoleLevel, tokens: PrismThemeTokens) -> Color {
        switch level {
        case .error: return tokens.destructive
        case .warn: return tokens.warning
        case .info: return tokens.secondaryAccent
        case .input: return tokens.accent
        case .result: return tokens.success
        case .log, .debug: return tokens.secondaryText
        }
    }
}
