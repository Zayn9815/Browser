import PrismCore
import SwiftUI

public struct FloatingMediaPillView: View {
    @State private var themeEngine = PrismThemeEngine.shared
    private let item: InterceptedMediaItem
    private let onPlay: () -> Void
    private let onDownload: () -> Void
    private let onDismiss: (() -> Void)?
    @State private var hapticCounter = 0

    public init(
        item: InterceptedMediaItem,
        onPlay: @escaping () -> Void,
        onDownload: @escaping () -> Void,
        onDismiss: (() -> Void)? = nil
    ) {
        self.item = item
        self.onPlay = onPlay
        self.onDownload = onDownload
        self.onDismiss = onDismiss
    }

    private var downloadButtonTitle: String {
        item.containerHint == .m3u8 ? "Download HLS" : "Download"
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        if !item.isDRMProtected {
            // Strictly no SwiftUI Menu inside GlassEffectContainer
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        hapticCounter += 1
                        onPlay()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(tokens.accent)
                            Text("Play")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(tokens.primaryText)
                            if let height = item.videoHeight, height > 0 {
                                Text("\(height)p")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(tokens.secondaryText)
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .prismGlassPill(interactive: true)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(
                        item.videoHeight.map { $0 > 0 ? "Play \($0)p video in PrismPlayer" : "Play video in PrismPlayer" }
                            ?? "Play video in PrismPlayer"
                    )

                    Button {
                        hapticCounter += 1
                        onDownload()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.subheadline.weight(.bold))
                            Text(downloadButtonTitle)
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(tokens.accentText)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .prismGlassPill(prominent: true, interactive: true)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(downloadButtonTitle) \(item.title)")

                    if let onDismiss {
                        Button {
                            hapticCounter += 1
                            onDismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(tokens.secondaryText)
                                .frame(width: 44, height: 44)
                                .prismGlassPill(interactive: true)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Dismiss detected media")
                    }
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 16)
                    .onEnded { value in
                        guard let onDismiss else { return }
                        if value.translation.height > 24 && abs(value.translation.height) > abs(value.translation.width) {
                            hapticCounter += 1
                            onDismiss()
                        }
                    }
            )
            .sensoryFeedback(.impact(flexibility: .solid, intensity: 0.7), trigger: hapticCounter)
        }
    }
}
