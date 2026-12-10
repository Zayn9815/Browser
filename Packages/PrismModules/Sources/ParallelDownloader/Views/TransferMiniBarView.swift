import PrismCore
import SwiftUI
import VaultManager

/// Compact floating Liquid Glass bar displaying live download speed + ETA and/or Now Playing background audio.
/// Positioned neatly above the Omnibox (Bottom mode) or above the bottom safe area (Top mode).
public struct TransferMiniBarView: View {
    @Bindable private var downloadStore: ParallelDownloadStore
    @Bindable private var audioCenter: BackgroundAudioCenter
    @State private var themeEngine = PrismThemeEngine.shared
    @Namespace private var transferNamespace
    private let onOpenDownloads: () -> Void

    public init(
        downloadStore: ParallelDownloadStore,
        audioCenter: BackgroundAudioCenter = .shared,
        onOpenDownloads: @escaping () -> Void
    ) {
        self.downloadStore = downloadStore
        self.audioCenter = audioCenter
        self.onOpenDownloads = onOpenDownloads
    }

    private var downloadVoiceOverSummary: String {
        let count = downloadStore.activeCount
        let speed = "\(ByteCountFormatter.string(fromByteCount: Int64(downloadStore.aggregateBytesPerSecond), countStyle: .file)) per second"
        let eta = downloadStore.compactAggregateETA
        let base = "\(count) active download\(count == 1 ? "" : "s"), \(speed)"
        return eta.isEmpty ? base : "\(base), estimated time remaining \(eta)"
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        let hasDownloads = downloadStore.activeCount > 0
        let hasAudio = audioCenter.hasActiveTrack

        if hasDownloads || hasAudio {
            GlassEffectContainer(spacing: PrismChromeMetrics.spacingSM) {
                HStack(spacing: PrismChromeMetrics.spacingSM) {
                    if hasDownloads {
                        downloadStatusPill(tokens: tokens)
                    }

                    if hasDownloads && hasAudio {
                        compactAudioTogglePill(tokens: tokens)
                    } else if hasAudio {
                        fullAudioMiniBar(tokens: tokens)
                    }
                }
            }
        }
    }

    private func downloadStatusPill(tokens: PrismThemeTokens) -> some View {
        Button(action: onOpenDownloads) {
            HStack(spacing: PrismChromeMetrics.spacingSM) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(PrismChromeMetrics.pillIconFont)
                    .foregroundStyle(tokens.accent)

                Text("\(downloadStore.activeCount)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(tokens.primaryText)

                Text("•")
                    .font(.caption2)
                    .foregroundStyle(tokens.secondaryText)
                    .accessibilityHidden(true)

                Text("\(ByteCountFormatter.string(fromByteCount: Int64(downloadStore.aggregateBytesPerSecond), countStyle: .file))/s")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(tokens.accent)

                if !downloadStore.compactAggregateETA.isEmpty {
                    Text("•")
                        .font(.caption2)
                        .foregroundStyle(tokens.secondaryText)
                        .accessibilityHidden(true)
                    Text(downloadStore.compactAggregateETA)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(tokens.secondaryText)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, PrismChromeMetrics.spacingLG)
            .frame(minHeight: PrismChromeMetrics.minTapTarget)
            .prismGlassPill(interactive: true)
            .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .glassEffectID("transferDownloadPill", in: transferNamespace)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(downloadVoiceOverSummary)
        .accessibilityHint("Opens Downloads")
    }

    private func compactAudioTogglePill(tokens: PrismThemeTokens) -> some View {
        Button {
            audioCenter.togglePlayPause()
        } label: {
            HStack(spacing: PrismChromeMetrics.spacingSM) {
                Image(systemName: "waveform")
                    .font(PrismChromeMetrics.compactIconFont)
                    .foregroundStyle(tokens.accent)
                Image(systemName: audioCenter.isPlaying ? "pause.fill" : "play.fill")
                    .font(PrismChromeMetrics.compactIconFont)
                    .foregroundStyle(tokens.primaryText)
            }
            .padding(.horizontal, PrismChromeMetrics.spacingMD)
            .frame(
                minWidth: PrismChromeMetrics.minTapTarget,
                minHeight: PrismChromeMetrics.minTapTarget
            )
            .prismGlassPill(interactive: true)
            .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .glassEffectID("transferAudioPill", in: transferNamespace)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(audioCenter.isPlaying ? "Pause" : "Play") \(audioCenter.currentTitle)")
    }

    private func fullAudioMiniBar(tokens: PrismThemeTokens) -> some View {
        HStack(spacing: PrismChromeMetrics.spacingSM) {
            Image(systemName: "waveform")
                .font(PrismChromeMetrics.pillIconFont)
                .foregroundStyle(tokens.accent)
                .accessibilityHidden(true)

            Text(audioCenter.currentTitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tokens.primaryText)
                .lineLimit(1)

            Spacer(minLength: PrismChromeMetrics.spacingXS)

            Button {
                audioCenter.togglePlayPause()
            } label: {
                Image(systemName: audioCenter.isPlaying ? "pause.fill" : "play.fill")
                    .font(PrismChromeMetrics.compactIconFont)
                    .foregroundStyle(tokens.primaryText)
                    .frame(
                        width: PrismChromeMetrics.minTapTarget,
                        height: PrismChromeMetrics.minTapTarget
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(audioCenter.isPlaying ? "Pause" : "Play") \(audioCenter.currentTitle)")

            Button {
                audioCenter.stop()
            } label: {
                Image(systemName: "xmark")
                    .font(PrismChromeMetrics.compactIconFont)
                    .foregroundStyle(tokens.secondaryText)
                    .frame(
                        width: PrismChromeMetrics.minTapTarget,
                        height: PrismChromeMetrics.minTapTarget
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Stop \(audioCenter.currentTitle)")
        }
        .padding(.leading, PrismChromeMetrics.spacingLG)
        .padding(.trailing, PrismChromeMetrics.spacingXS)
        .frame(minHeight: PrismChromeMetrics.minTapTarget)
        .prismGlassPill()
        .glassEffectID("transferAudioPill", in: transferNamespace)
    }
}
