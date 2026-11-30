import ParallelDownloader
import PrismCore
import SDMCore
import SwiftUI

internal struct DownloadsSettingsView: View {
    @Bindable var downloadStore: ParallelDownloadStore
    @State private var themeEngine = PrismThemeEngine.shared

    var body: some View {
        let tokens = themeEngine.tokens
        List {
            Section {
                Picker("Default Downloader", selection: $downloadStore.defaultDownloaderMode) {
                    ForEach(PrismDefaultDownloaderMode.allCases) { mode in
                        Text(mode.displayTitle).tag(mode)
                    }
                }
                .prismGlassListRow()

                Picker("Default yt-dlp Quality", selection: $downloadStore.defaultYTDLPQuality) {
                    ForEach(YTDLPQualityPreset.allCases) { preset in
                        Text(preset.displayTitle).tag(preset)
                    }
                }
                .prismGlassListRow()

                LabeledContent("Bundled yt-dlp", value: YTDLPExtractorService.bundledVersionSummary())
                    .prismGlassListRow()

                Picker("HTTP Engine Backend", selection: $downloadStore.preferredHTTPBackend) {
                    Text("libcurl Multi-Range").tag(DownloadEngineKind.libcurl)
                    Text("iOS Background URLSession").tag(DownloadEngineKind.urlSession)
                }
                .prismGlassListRow()

                Stepper(
                    "Connections per Download: \(downloadStore.defaultConnectionsPerDownload)",
                    value: $downloadStore.defaultConnectionsPerDownload,
                    in: 1...16
                )
                .prismGlassListRow()

                Stepper(
                    "Max Concurrent Downloads: \(downloadStore.maxConcurrentDownloads)",
                    value: $downloadStore.maxConcurrentDownloads,
                    in: 1...6
                )
                .prismGlassListRow()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Global Bandwidth Cap")
                        Spacer()
                        Text(downloadStore.globalBandwidthLimitBytesPerSec == 0
                            ? "Unlimited"
                            : "\(ByteCountFormatter.string(fromByteCount: Int64(downloadStore.globalBandwidthLimitBytesPerSec), countStyle: .file))/s")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(
                        value: Binding(
                            get: { Double(downloadStore.globalBandwidthLimitBytesPerSec) / 1_000_000.0 },
                            set: { downloadStore.globalBandwidthLimitBytesPerSec = UInt64(($0 * 1_000_000.0).rounded()) }
                        ),
                        in: 0...50,
                        step: 1
                    )
                    .tint(tokens.accent)
                }
                .prismGlassListRow()
            } header: {
                Text("Parallel Download Engine (SDMCore & HLS)")
            } footer: {
                Text("PrismDM Multi-Thread uses parallel byte-range chunks for direct files (with Range:0-0 probing) and concurrent N-worker segment downloading for HLS (.m3u8) streams.")
            }
        }
        .prismSettingsListStyle()
        .navigationTitle("Downloads & Engine")
        .navigationBarTitleDisplayMode(.inline)
    }
}
