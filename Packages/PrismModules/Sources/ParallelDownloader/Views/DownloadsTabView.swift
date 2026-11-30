import PrismCore
import SDMCore
import SwiftUI

public struct DownloadsTabView: View {
    @Bindable private var store: ParallelDownloadStore
    @State private var themeEngine = PrismThemeEngine.shared
    private let onPlayCompletedMedia: ((URL, String) -> Void)?
    private let onDismiss: (() -> Void)?

    @State private var showNewDownloadSheet = false
    @State private var filterSegment = 0
    @State private var errorAlertMessage: String?
    @State private var pendingDeleteItem: UnifiedDownloadItem?

    public init(
        store: ParallelDownloadStore,
        onPlayCompletedMedia: ((URL, String) -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.store = store
        self.onPlayCompletedMedia = onPlayCompletedMedia
        self.onDismiss = onDismiss
    }

    private var displayedItems: [UnifiedDownloadItem] {
        switch filterSegment {
        case 1:
            return store.items.filter(\.isActive)
        case 2:
            return store.items.filter { $0.state == .completed }
        default:
            return store.items
        }
    }

    private var emptyStateTitle: String {
        switch filterSegment {
        case 1:
            return "No Active Transfers"
        case 2:
            return "No Completed Downloads"
        default:
            return "No Downloads Yet"
        }
    }

    private var emptyStateIcon: String {
        switch filterSegment {
        case 1:
            return "bolt.horizontal.circle"
        case 2:
            return "checkmark.circle"
        default:
            return "arrow.down.circle"
        }
    }

    private var emptyStateDescription: String {
        switch filterSegment {
        case 1:
            return "Active HTTP, HLS, and yt-dlp transfers will appear here while downloading."
        case 2:
            return "Completed downloads will appear here once finished and saved to your Vault."
        default:
            return "Tap + to add a URL, or download any file or video stream directly from the browser or PrismPlayer."
        }
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Filter", selection: $filterSegment) {
                    Text("All (\(store.items.count))").tag(0)
                    Text("Active (\(store.activeCount))").tag(1)
                    Text("Done (\(store.completedCount))").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if store.activeCount > 0 {
                    aggregateTelemetryBanner(tokens: tokens)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                }

                List {
                    if let startupErr = store.engineStartupError {
                        Section {
                            Label(startupErr, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .prismGlassListRow()
                        }
                    }

                    if displayedItems.isEmpty {
                        ContentUnavailableView(
                            emptyStateTitle,
                            systemImage: emptyStateIcon,
                            description: Text(emptyStateDescription)
                        )
                        .prismGlassListRow()
                    } else {
                        ForEach(displayedItems) { item in
                            downloadCardRow(item, tokens: tokens)
                                .prismGlassListRow()
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    if item.state == .completed {
                                        Button(role: .destructive) {
                                            pendingDeleteItem = item
                                        } label: {
                                            Label("Delete File", systemImage: "trash.fill")
                                        }
                                    }
                                    Button {
                                        performAction { try await store.removeFromHistory(item.id) }
                                    } label: {
                                        Label("Remove", systemImage: "xmark.circle")
                                    }
                                    .tint(.orange)
                                }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            .background(PrismThemeBackdropView())
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationTitle("Downloads")
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Menu {
                        Button {
                            Task { await store.pauseAllActive() }
                        } label: {
                            Label("Pause All Active (\(store.activeCount))", systemImage: "pause.circle")
                        }
                        .disabled(store.activeCount == 0)

                        Button {
                            Task { await store.resumeAllPaused() }
                        } label: {
                            Label("Resume All Paused (\(store.pausedCount))", systemImage: "play.circle")
                        }
                        .disabled(store.pausedCount == 0)

                        Divider()

                        Button(role: .destructive) {
                            Task { await store.clearCompletedHistory() }
                        } label: {
                            Label("Clear Completed History (\(store.completedCount))", systemImage: "clock.arrow.circlepath")
                        }
                        .disabled(store.completedCount == 0)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Batch Download Actions")
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showNewDownloadSheet = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                    .accessibilityLabel("Add Download")

                    if let onDismiss {
                        Button("Done", action: onDismiss)
                            .fontWeight(.semibold)
                    }
                }
            }
            .sheet(isPresented: $showNewDownloadSheet) {
                NewDownloadSheet(store: store)
            }
            .confirmationDialog(
                "Delete downloaded file?",
                isPresented: Binding(
                    get: { pendingDeleteItem != nil },
                    set: { if !$0 { pendingDeleteItem = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingDeleteItem
            ) { item in
                Button("Delete File & History", role: .destructive) {
                    pendingDeleteItem = nil
                    performAction { try await store.deleteWithFinalizedFile(item.id) }
                }
                Button("Cancel", role: .cancel) {
                    pendingDeleteItem = nil
                }
            } message: { item in
                Text("This permanently deletes “\(item.resolvedFilename)” from your Vault and removes it from download history.")
            }
            .alert("Transfer Action Failed", isPresented: Binding(
                get: { errorAlertMessage != nil },
                set: { if !$0 { errorAlertMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorAlertMessage = nil }
            } message: {
                Text(errorAlertMessage ?? "")
            }
        }
        .preferredColorScheme(tokens.preferredColorScheme)
        .tint(tokens.accent)
    }

    private func aggregateTelemetryBanner(tokens: PrismThemeTokens) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "bolt.horizontal.fill")
                .foregroundStyle(tokens.accent)
            Text("\(store.activeCount) Active Transfer\(store.activeCount == 1 ? "" : "s")")
                .font(.caption.weight(.semibold))
                .foregroundStyle(tokens.primaryText)
            Spacer()
            HStack(spacing: 6) {
                Text("\(ByteCountFormatter.string(fromByteCount: Int64(store.aggregateBytesPerSecond), countStyle: .file))/s")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(tokens.accent)
                if !store.compactAggregateETA.isEmpty {
                    Text("•")
                        .font(.caption2)
                        .foregroundStyle(tokens.secondaryText)
                    Text(store.compactAggregateETA)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(tokens.secondaryText)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .prismGlassCard(cornerRadius: 16)
    }

    private func downloadCardRow(_ item: UnifiedDownloadItem, tokens: PrismThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.resolvedFilename)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tokens.primaryText)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(item.backend.displayTitle)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(tokens.accent)
                        Text("•")
                            .font(.caption2)
                            .foregroundStyle(tokens.secondaryText)
                        Text(stateLabel(for: item.state))
                            .font(.caption2)
                            .foregroundStyle(tokens.secondaryText)
                    }
                }
                Spacer(minLength: 4)
                rowActionButtons(for: item, tokens: tokens)
            }

            // Segmented chunk visualization for BOTH multi-range HTTP and parallel chunked HLS
            if !item.segments.isEmpty {
                SegmentRangeBarView(
                    segments: item.segments,
                    totalBytes: item.totalBytes,
                    accentColor: tokens.accent,
                    trackColor: tokens.hairline
                )
                .frame(height: 8)
            } else if let fraction = item.progressFraction {
                ProgressView(value: fraction)
                    .tint(item.state == .completed ? .green : tokens.accent)
            } else if item.isActive {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(tokens.accent)
            }

            HStack(spacing: 6) {
                Text(item.formattedSizeRatio)
                    .foregroundStyle(tokens.secondaryText)

                if item.isActive && item.speedBytesPerSecond > 0 {
                    Text("•")
                        .foregroundStyle(tokens.secondaryText)
                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(item.speedBytesPerSecond), countStyle: .file))/s")
                        .foregroundStyle(tokens.accent)
                        .fontWeight(.semibold)
                }

                Spacer(minLength: 4)

                if !item.segments.isEmpty && item.isActive {
                    Text("\(item.segments.count) ch")
                        .foregroundStyle(tokens.tertiaryText)
                }

                if item.isActive && !item.formattedETALabel.isEmpty {
                    Text(item.formattedETALabel)
                        .foregroundStyle(tokens.primaryText.opacity(0.86))
                        .fontWeight(.medium)
                }
            }
            .font(.caption2.monospacedDigit())

            if let error = item.errorMessage, !error.isEmpty {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(tokens.destructive)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            if item.state == .completed, let dst = item.destinationURL {
                Button {
                    onPlayCompletedMedia?(dst, item.resolvedFilename)
                } label: {
                    Label("Play in PrismPlayer", systemImage: "play.fill")
                }

                ShareLink(item: dst) {
                    Label("Share File", systemImage: "square.and.arrow.up")
                }
            }

            Button {
                performAction { try await store.removeFromHistory(item.id) }
            } label: {
                Label("Remove from History (Keep File)", systemImage: "clock.arrow.circlepath")
            }

            if item.state == .completed {
                Button(role: .destructive) {
                    pendingDeleteItem = item
                } label: {
                    Label("Delete File & History", systemImage: "trash.fill")
                }
            }
        }
    }

    @ViewBuilder
    private func rowActionButtons(for item: UnifiedDownloadItem, tokens: PrismThemeTokens) -> some View {
        HStack(spacing: 2) {
            switch item.state {
            case .downloading, .probing, .queued, .retrying:
                Button {
                    performAction { try await store.pause(item.id) }
                } label: {
                    Image(systemName: "pause.circle.fill")
                        .font(.title3)
                        .foregroundStyle(tokens.primaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Pause \(item.resolvedFilename)")

                Button {
                    performAction { try await store.cancel(item.id) }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(tokens.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Cancel \(item.resolvedFilename)")

            case .paused:
                Button {
                    performAction { try await store.resume(item.id) }
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(tokens.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Resume \(item.resolvedFilename)")

            case .failed, .cancelled:
                Button {
                    performAction { try await store.retry(item.id) }
                } label: {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.title3)
                        .foregroundStyle(tokens.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Retry \(item.resolvedFilename)")

            case .completed:
                if let dst = item.destinationURL, isPlayableMedia(dst) {
                    Button {
                        onPlayCompletedMedia?(dst, item.resolvedFilename)
                    } label: {
                        Image(systemName: "play.circle.fill")
                            .font(.title3)
                            .foregroundStyle(tokens.accent)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Play \(item.resolvedFilename)")
                }

            default:
                EmptyView()
            }
        }
    }

    private func performAction(_ work: @escaping () async throws -> Void) {
        Task { @MainActor in
            do {
                try await work()
            } catch {
                errorAlertMessage = error.localizedDescription
            }
        }
    }

    private func isPlayableMedia(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ["mp4", "mov", "m4v", "mkv", "avi", "webm", "flv", "ts", "mp3", "m4a", "aac", "wav", "flac", "ogg", "opus"].contains(ext)
    }

    private func stateLabel(for state: DownloadState) -> String {
        switch state {
        case .created: return "Created"
        case .probing: return "Probing"
        case .queued: return "Queued"
        case .downloading: return "Downloading"
        case .pausing: return "Pausing"
        case .paused: return "Paused"
        case .retrying: return "Retrying"
        case .finalizing: return "Remuxing"
        case .completed: return "Completed"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }
}

/// Visualizes per-range chunk progress for both SDMCore multi-connection libcurl and Parallel HLS downloads.
private struct SegmentRangeBarView: View {
    let segments: [DownloadSegmentSnapshot]
    let totalBytes: UInt64?
    let accentColor: Color
    let trackColor: Color

    private var effectiveTotalBytes: UInt64? {
        if let total = totalBytes, total > 0 {
            return total
        }
        let maxEnd = segments.map { $0.start &+ $0.totalBytes }.max() ?? 0
        return maxEnd > 0 ? maxEnd : nil
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor)

                if let total = effectiveTotalBytes, total > 0 {
                    ForEach(segments) { seg in
                        let startFrac = Double(seg.start) / Double(total)
                        let doneFrac = Double(seg.downloadedBytes) / Double(total)
                        let isComplete = seg.totalBytes > 0 && seg.downloadedBytes >= seg.totalBytes
                        RoundedRectangle(cornerRadius: 3)
                            .fill(isComplete ? Color.green : accentColor)
                            .frame(
                                width: max(2, geo.size.width * CGFloat(doneFrac)),
                                height: geo.size.height
                            )
                            .offset(x: geo.size.width * CGFloat(startFrac))
                    }
                } else if !segments.isEmpty {
                    let count = CGFloat(segments.count)
                    let slotWidth = geo.size.width / count
                    ForEach(Array(segments.enumerated()), id: \.element.id) { index, seg in
                        let ratio: Double = {
                            if seg.totalBytes > 0 {
                                return min(1.0, Double(seg.downloadedBytes) / Double(seg.totalBytes))
                            }
                            return seg.downloadedBytes > 0 ? 1.0 : 0.0
                        }()
                        let isComplete = ratio >= 1.0
                        if ratio > 0 {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(isComplete ? Color.green : accentColor)
                                .frame(
                                    width: max(2, slotWidth * CGFloat(ratio)),
                                    height: geo.size.height
                                )
                                .offset(x: slotWidth * CGFloat(index))
                        }
                    }
                }
            }
            .clipShape(Capsule())
        }
    }
}
