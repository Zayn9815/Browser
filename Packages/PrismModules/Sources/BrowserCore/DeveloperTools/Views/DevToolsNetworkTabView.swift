import PrismCore
import SwiftUI

public struct DevToolsNetworkTabView: View {
    @Environment(PrismThemeEngine.self) private var themeEngine

    private let sessionStore: DevToolsSessionStore
    @State private var selectedEntry: DevToolsNetworkEntry?

    public init(sessionStore: DevToolsSessionStore) {
        self.sessionStore = sessionStore
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        @Bindable var store = sessionStore

        let query = sessionStore.networkFilterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = sessionStore.networkEntries.filter { entry in
            guard !query.isEmpty else { return true }
            return entry.url.lowercased().contains(query) || entry.method.lowercased().contains(query)
        }.reversed()

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Filter URL or method...", text: $store.networkFilterText)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                Button {
                    sessionStore.clearNetwork()
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(tokens.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear network log")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            if filtered.isEmpty {
                Spacer()
                Text("No fetch/XHR requests captured yet.")
                    .font(.caption)
                    .foregroundStyle(tokens.secondaryText)
                Spacer()
            } else {
                List(Array(filtered)) { entry in
                    Button {
                        selectedEntry = entry
                    } label: {
                        HStack(spacing: 8) {
                            statusBadge(for: entry, tokens: tokens)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(entry.method)
                                        .font(.caption2.bold().monospaced())
                                        .foregroundStyle(tokens.accent)
                                    Text(entry.transport.uppercased())
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(tokens.tertiaryText)
                                    Spacer()
                                    if let ms = entry.durationMs {
                                        Text("\(ms) ms")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(tokens.secondaryText)
                                    }
                                }
                                Text(entry.url)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(tokens.primaryText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                    .listRowBackground(tokens.plainCellSurface)
                }
                .listStyle(.plain)
            }
        }
        .sheet(item: $selectedEntry) { entry in
            networkDetailSheet(entry: entry, tokens: tokens)
        }
    }

    @ViewBuilder
    private func statusBadge(for entry: DevToolsNetworkEntry, tokens: PrismThemeTokens) -> some View {
        let code = entry.statusCode
        let label = code.map(String.init) ?? "…"
        let color: Color = {
            guard let code else { return tokens.secondaryText }
            if code == 0 || code >= 400 { return tokens.destructive }
            if code >= 300 { return tokens.warning }
            return tokens.success
        }()
        Text(label)
            .font(.caption2.bold().monospacedDigit())
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(color.opacity(0.20), in: Capsule())
            .foregroundStyle(color)
    }

    @ViewBuilder
    private func networkDetailSheet(entry: DevToolsNetworkEntry, tokens: PrismThemeTokens) -> some View {
        NavigationStack {
            List {
                Section("Summary") {
                    LabeledContent("Method", value: entry.method)
                    LabeledContent("Transport", value: entry.transport.uppercased())
                    if let status = entry.statusCode {
                        LabeledContent("Status", value: String(status))
                    }
                    if let ms = entry.durationMs {
                        LabeledContent("Duration", value: "\(ms) ms")
                    }
                    LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: Int64(entry.responseSizeBytes), countStyle: .file))
                    Text(entry.url)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }

                if !entry.requestHeaders.isEmpty {
                    Section("Request Headers") {
                        ForEach(entry.requestHeaders.keys.sorted(), id: \.self) { key in
                            LabeledContent(key, value: entry.requestHeaders[key] ?? "")
                                .font(.caption.monospaced())
                        }
                    }
                }

                if !entry.responseHeaders.isEmpty {
                    Section("Response Headers") {
                        ForEach(entry.responseHeaders.keys.sorted(), id: \.self) { key in
                            LabeledContent(key, value: entry.responseHeaders[key] ?? "")
                                .font(.caption.monospaced())
                        }
                    }
                }

                Section("Response Preview (64 KB Cap)") {
                    Text(entry.responsePreview.isEmpty ? "(Empty body)" : entry.responsePreview)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("Request Detail")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { selectedEntry = nil }
                }
            }
            .prismThemedScrollChrome()
        }
    }
}
