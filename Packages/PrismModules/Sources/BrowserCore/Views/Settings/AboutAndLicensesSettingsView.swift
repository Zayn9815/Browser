import MediaInterceptor
import ParallelDownloader
import PrismCore
import PrismPlayer
import SwiftUI
import VaultManager

internal struct AboutAndLicensesSettingsView: View {
    var body: some View {
        List {
            Section("Application") {
                LabeledContent(
                    "Version",
                    value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
                )
                .prismGlassListRow()
                LabeledContent(
                    "Build",
                    value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
                )
                .prismGlassListRow()
            }

            Section("Native Engines & Legal") {
                LabeledContent("Download Core", value: ParallelDownloaderEngineDiagnostics.sdmCoreVersionSummary)
                    .prismGlassListRow()
                LabeledContent("HLS Remux Core", value: ParallelDownloaderEngineDiagnostics.ffmpegVersionSummary)
                    .prismGlassListRow()
                LabeledContent("Universal Player", value: PrismPlayerEngineDiagnostics.mpvAPIVersionSummary)
                    .prismGlassListRow()
                LabeledContent("Vault Archive", value: VaultEngineDiagnostics.archiveEngineSummary)
                    .prismGlassListRow()
                LabeledContent("Crash Diagnostics", value: PrismCrashManager.diagnosticsVersionSummary)
                    .prismGlassListRow()
                LabeledContent("Media Bridge", value: "Schema v\(MediaInterceptorBridgeInfo.loadSchemaVersion())")
                    .prismGlassListRow()

                NavigationLink("Engine & Open Source Licenses") {
                    OpenSourceLicensesView()
                }
                .prismGlassListRow()
            }
        }
        .prismSettingsListStyle()
        .navigationTitle("About & Licenses")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct OpenSourceLicensesView: View {
    private let notices: [(title: String, license: String, detail: String)] = [
        (
            "SwiftyDownloadManager (SDMCore & CurlBinary)",
            "FSL-1.1-MIT • Copyright 2026 Kyle Ye",
            "Integrates only the iOS arm64 SDMCore C++20 libcurl + URLSession transfer engine and bundled Mozilla CA certificate bundle (cacert.pem). No SwiftyDownloadManager brand assets, icons, or trademarks are included. Subcomponents: libcurl (curl License), OpenSSL (Apache-2.0), Mozilla NSS CA Bundle (MPL-2.0)."
        ),
        (
            "FFmpegKit & libmpv (kingslay/FFmpegKit 9.0.2)",
            "LGPL-2.1-or-later / MIT / BSD",
            "Powers in-process Libavformat/Libavcodec HTTPS HLS-to-MP4 remuxing (-c copy, aac_adtstoasc) and libmpv + VideoToolbox + MoltenVK universal container playback (MKV, AVI, WebM, FLV, ASS/SSA)."
        ),
        (
            "ZIPFoundation (0.9.21)",
            "MIT License • Copyright Thomas Zoechling",
            "Provides in-app Vault ZIP archive compression and path-traversal-validated extraction."
        ),
        (
            "Mozilla Readability.js (0.6.0)",
            "Apache-2.0 / MPL-2.0 • Mozilla Corporation",
            "Runs isolated in WebKit's .defaultClient world to extract clean Reader Mode articles."
        ),
        (
            "ytdlp-apple, yt-dlp, yt-dlp-ejs, Python & certifi",
            "MIT / Unlicense / PSF / MPL-2.0",
            "Bundles lazy on-device Python 3.14 (BeeWare Python-Apple-support), yt-dlp, yt-dlp-ejs (Apple JavaScriptCore challenge solver), and certifi CA certificates for multi-site media extraction."
        ),
        (
            "KSCrash (2.6.1)",
            "MIT License • Copyright Karl Stenerud",
            "Provides 100% local offline Mach exception, POSIX signal, C++/NSException, and watchdog crash report capture formatted in Apple symbolicated style for on-device diagnostics."
        ),
        (
            "EasyList & EasyPrivacy Filter Packs",
            "GPL-3.0 / CC-BY-SA-3.0",
            "Compiled and sharded at build time into WebKit Content Blocker JSON lists (<= 125,000 rules per shard) for offline ad and tracker blocking."
        ),
    ]

    @State private var themeEngine = PrismThemeEngine.shared

    var body: some View {
        let tokens = themeEngine.tokens
        List {
            ForEach(notices, id: \.title) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title)
                        .font(.headline)
                    Text(item.license)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tokens.accent)
                    Text(item.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .prismGlassListRow()
            }
        }
        .prismSettingsListStyle()
        .navigationTitle("Open Source Licenses")
        .navigationBarTitleDisplayMode(.inline)
    }
}
