import ParallelDownloader
import PrismCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct DiagnosticsLogDocument: Transferable, Sendable {
    let text: String
    let filename: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { document in
            Data(document.text.utf8)
        }
        .suggestedFileName { document in
            document.filename
        }
    }
}

public struct DiagnosticsLogsView: View {
    @Bindable private var downloadStore: ParallelDownloadStore
    @State private var crashManager = PrismCrashManager.shared
    @State private var themeEngine = PrismThemeEngine.shared

    @State private var selectedSegment = 0
    @State private var selectedCategory: PrismLogCategory? = nil
    @State private var searchText = ""
    @State private var allEntries: [PrismLogEntry] = []
    @State private var copiedConfirmation = false
    @State private var selectedCrashReport: PrismCrashReportSummary?
    @State private var loadedCrashReportText: String = ""
    @State private var isLoadingCrashText = false
    @State private var showClearLogsConfirm = false
    @State private var showClearCrashesConfirm = false

    public init(downloadStore: ParallelDownloadStore) {
        self.downloadStore = downloadStore
    }

    private var hasActiveFilter: Bool {
        selectedCategory != nil || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var filteredLogs: [PrismLogEntry] {
        var result = allEntries
        if selectedSegment == 1 {
            result = result.filter { $0.severity.isWarningOrError }
        }
        if let selectedCategory {
            result = result.filter { $0.category == selectedCategory }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            result = result.filter {
                $0.message.localizedCaseInsensitiveContains(q) ||
                $0.category.rawValue.localizedCaseInsensitiveContains(q) ||
                $0.file.localizedCaseInsensitiveContains(q)
            }
        }
        return result.reversed()
    }

    private var warningErrorCount: Int {
        allEntries.filter { $0.severity.isWarningOrError }.count
    }

    private var exportedLogsDocument: DiagnosticsLogDocument {
        let exportText = PrismLogCenter.formatForAntigravity(
            entries: filteredLogs,
            activeDownloader: downloadStore.defaultDownloaderMode.displayTitle,
            activeTheme: themeEngine.selectedTheme.displayName
        )
        return DiagnosticsLogDocument(text: exportText, filename: "PrismDM_Diagnostics.log")
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        ZStack {
            PrismThemeBackdropView()

            VStack(spacing: 0) {
                Picker("Diagnostics Section", selection: $selectedSegment) {
                    Text("All Logs (\(allEntries.count))").tag(0)
                    Text("Errors (\(warningErrorCount))").tag(1)
                    Text("Crashes (\(crashManager.crashCount))").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if selectedSegment < 2 {
                    categoryFilterBar(tokens: tokens)
                    logsListView(tokens: tokens)
                } else {
                    crashReportsListView(tokens: tokens)
                }
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .preferredColorScheme(tokens.preferredColorScheme)
        .navigationTitle("Diagnostics & Logs")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Filter logs by message or module")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if selectedSegment < 2 {
                    Button {
                        Task { await copyDiagnosticLogs() }
                    } label: {
                        Image(systemName: copiedConfirmation ? "checkmark.circle.fill" : "doc.on.doc")
                    }
                    .accessibilityLabel("Copy Diagnostic Logs")

                    ShareLink(
                        item: exportedLogsDocument,
                        preview: SharePreview("PrismDM Diagnostics", image: Image(systemName: "doc.text"))
                    ) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share Diagnostic Logs")

                    Button(role: .destructive) {
                        showClearLogsConfirm = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(allEntries.isEmpty)
                    .accessibilityLabel("Clear Logs")
                } else if !crashManager.crashSummaries.isEmpty {
                    Button(role: .destructive) {
                        showClearCrashesConfirm = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("Clear All Crash Reports")
                }
            }
        }
        .confirmationDialog(
            "Clear all diagnostic logs?",
            isPresented: $showClearLogsConfirm,
            titleVisibility: .visible
        ) {
            Button("Clear Logs", role: .destructive) {
                Task {
                    await PrismLogCenter.shared.clearAll()
                    await refreshDiagnostics()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all locally stored diagnostic log entries from this device.")
        }
        .confirmationDialog(
            "Clear all crash reports?",
            isPresented: $showClearCrashesConfirm,
            titleVisibility: .visible
        ) {
            Button("Clear Crash Reports", role: .destructive) {
                crashManager.deleteAllReports()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes all locally captured crash reports.")
        }
        .task {
            await refreshDiagnostics()
        }
        .sheet(item: $selectedCrashReport) { summary in
            NavigationStack {
                Group {
                    if isLoadingCrashText {
                        ProgressView("Formatting crash report…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView([.vertical, .horizontal]) {
                            Text(loadedCrashReportText)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(tokens.primaryText)
                                .textSelection(.enabled)
                                .padding(14)
                        }
                    }
                }
                .prismThemedScrollChrome()
                .navigationTitle(summary.exceptionOrSignal)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarLeading) {
                        Button {
                            UIPasteboard.general.string = loadedCrashReportText
                            flashCopiedConfirmation()
                        } label: {
                            Label("Copy", systemImage: copiedConfirmation ? "checkmark" : "doc.on.doc")
                        }
                        .disabled(loadedCrashReportText.isEmpty)

                        if !loadedCrashReportText.isEmpty {
                            ShareLink(
                                item: DiagnosticsLogDocument(
                                    text: loadedCrashReportText,
                                    filename: "PrismDM_Crash_\(summary.id).crash"
                                ),
                                preview: SharePreview(
                                    "PrismDM Crash \(summary.id)",
                                    image: Image(systemName: "exclamationmark.triangle")
                                )
                            ) {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .accessibilityLabel("Share Crash Report")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { selectedCrashReport = nil }
                            .fontWeight(.semibold)
                    }
                }
            }
            .prismThemedSheetChrome()
            .task(id: selectedCrashReport?.id) {
                guard let current = selectedCrashReport else { return }
                isLoadingCrashText = true
                loadedCrashReportText = ""
                let reportText = await crashManager.loadFormattedAppleReport(
                    reportID: current.id,
                    activeDownloader: downloadStore.defaultDownloaderMode.displayTitle,
                    activeTheme: themeEngine.selectedTheme.displayName
                )
                guard !Task.isCancelled else { return }
                loadedCrashReportText = reportText
                isLoadingCrashText = false
            }
        }
        .tint(tokens.accent)
    }

    private func categoryFilterBar(tokens: PrismThemeTokens) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(title: "All", isSelected: selectedCategory == nil, tokens: tokens) {
                    selectedCategory = nil
                }
                ForEach(PrismLogCategory.allCases) { cat in
                    filterChip(title: cat.rawValue, isSelected: selectedCategory == cat, tokens: tokens) {
                        selectedCategory = (selectedCategory == cat) ? nil : cat
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
    }

    private func filterChip(
        title: String,
        isSelected: Bool,
        tokens: PrismThemeTokens,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? tokens.accentText : tokens.primaryText)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .prismGlassPill(prominent: isSelected, interactive: true)
                .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func logsListView(tokens: PrismThemeTokens) -> some View {
        List {
            Section {
                Button {
                    Task { await copyDiagnosticLogs() }
                } label: {
                    HStack {
                        Label(
                            copiedConfirmation ? "Copied to Clipboard" : "Copy Diagnostic Logs",
                            systemImage: copiedConfirmation ? "checkmark.circle.fill" : "doc.on.clipboard.fill"
                        )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tokens.accent)
                        Spacer()
                        Text("Copy Text")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .prismGlassListRow()
            }

            if filteredLogs.isEmpty {
                Section {
                    if hasActiveFilter {
                        ContentUnavailableView {
                            Label("No Matching Logs", systemImage: "line.3.horizontal.decrease.circle")
                        } description: {
                            Text("No log entries match your current category or search filter.")
                        } actions: {
                            Button("Reset Filters") {
                                selectedCategory = nil
                                searchText = ""
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(tokens.accent)
                        }
                        .prismGlassListRow()
                    } else {
                        ContentUnavailableView(
                            selectedSegment == 1 ? "No Warnings or Errors" : "No Logs Recorded Yet",
                            systemImage: selectedSegment == 1 ? "checkmark.shield.fill" : "doc.text.magnifyingglass",
                            description: Text("All logs stay strictly local on your iPhone with tokens, cookies, and private URLs redacted.")
                        )
                        .prismGlassListRow()
                    }
                }
            } else {
                Section("\(filteredLogs.count) Entry(s)") {
                    ForEach(filteredLogs) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(entry.severity.badgeLabel)
                                    .font(.caption2.weight(.bold).monospaced())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(severityColor(entry.severity), in: Capsule())

                                Text(entry.category.rawValue)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)

                                Spacer()

                                Text(shortTimestamp(entry.timestampISO8601))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }

                            Text(entry.message)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)

                            Text("\(entry.file):\(entry.line)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 2)
                        .prismGlassListRow()
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable {
            await refreshDiagnostics()
        }
    }

    private func crashReportsListView(tokens: PrismThemeTokens) -> some View {
        List {
            if crashManager.crashSummaries.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No Crash Reports",
                        systemImage: "checkmark.seal.fill",
                        description: Text("Local crash reporting runs 100% offline. Any unexpected termination is captured here for inspection.")
                    )
                    .prismGlassListRow()
                }
            } else {
                Section("Captured Local Crash Reports") {
                    ForEach(crashManager.crashSummaries) { summary in
                        Button {
                            selectedCrashReport = summary
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(summary.exceptionOrSignal)
                                        .font(.subheadline.weight(.bold).monospaced())
                                        .foregroundStyle(.red)
                                    Spacer()
                                    Text(summary.date, style: .relative)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Text(summary.crashedThread)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(summary.reason)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .padding(.vertical, 2)
                        }
                        .prismGlassListRow()
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                crashManager.deleteReport(id: summary.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable {
            crashManager.refreshSummaries()
        }
    }

    private func refreshDiagnostics() async {
        crashManager.refreshSummaries()
        allEntries = await PrismLogCenter.shared.allEntries()
    }

    private func copyDiagnosticLogs() async {
        let text = PrismLogCenter.formatForAntigravity(
            entries: filteredLogs,
            activeDownloader: downloadStore.defaultDownloaderMode.displayTitle,
            activeTheme: themeEngine.selectedTheme.displayName
        )
        UIPasteboard.general.string = text
        flashCopiedConfirmation()
    }

    private func flashCopiedConfirmation() {
        copiedConfirmation = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.0))
            copiedConfirmation = false
        }
    }

    private func severityColor(_ severity: PrismLogSeverity) -> Color {
        switch severity {
        case .debug: return .gray
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        case .fault: return .purple
        }
    }

    private func shortTimestamp(_ iso: String) -> String {
        if let tIdx = iso.firstIndex(of: "T") {
            let afterT = iso[iso.index(after: tIdx)...]
            return String(afterT.prefix(8))
        }
        return iso
    }
}
