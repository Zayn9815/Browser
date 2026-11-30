import Observation
import PrismCore
import SwiftUI

@Observable
@MainActor
public final class PlayerHUDViewModel {
    public let source: PlayableSource
    public let coreKind: PlaybackCoreKind
    public let canDownload: Bool

    private let avEngine: NativeAVPlayerEngine
    private let mpvEngine: MPVUniversalEngine
    private let orientationController: OrientationLockController

    public var isHUDVisible: Bool = true
    public var isHUDLocked: Bool = false
    public var activeIndicator: ActivePlayerGestureIndicator?

    public var onClose: () -> Void
    public var onTogglePlayPause: () -> Void
    public var onSkip: (Double) -> Void
    public var onSeek: (Double) -> Void
    public var onSelectSpeed: (Float) -> Void
    public var onCycleAspectMode: () -> Void
    public var onTogglePiP: () -> Void
    public var onToggleOrientation: () -> Void
    public var onToggleLock: () -> Void
    public var onSelectAudioTrack: (Int) -> Void
    public var onSelectSubtitleTrack: (Int?) -> Void
    public var onTapDownload: () -> Void

    public var isPlaying: Bool {
        coreKind == .nativeAVPlayer ? avEngine.isPlaying : mpvEngine.isPlaying
    }

    public var currentTimeSeconds: Double {
        coreKind == .nativeAVPlayer ? avEngine.currentTimeSeconds : mpvEngine.currentTimeSeconds
    }

    public var durationSeconds: Double {
        coreKind == .nativeAVPlayer ? avEngine.durationSeconds : mpvEngine.durationSeconds
    }

    public var bufferedSeconds: Double {
        coreKind == .nativeAVPlayer ? avEngine.bufferedSeconds : mpvEngine.bufferedSeconds
    }

    public var playbackRate: Float {
        coreKind == .nativeAVPlayer ? avEngine.playbackRate : mpvEngine.playbackRate
    }

    public var aspectMode: PlayerAspectMode {
        coreKind == .nativeAVPlayer ? avEngine.aspectMode : mpvEngine.aspectMode
    }

    public var isPiPSupported: Bool {
        coreKind == .nativeAVPlayer && avEngine.isPiPSupported
    }

    public var isLandscapeLocked: Bool {
        orientationController.isCurrentlyLandscape
    }

    public var audioTracks: [PlayerMediaTrack] {
        coreKind == .nativeAVPlayer ? avEngine.audioTracks : mpvEngine.audioTracks
    }

    public var subtitleTracks: [PlayerMediaTrack] {
        coreKind == .nativeAVPlayer ? avEngine.subtitleTracks : mpvEngine.subtitleTracks
    }

    public var selectedAudioTrackID: Int? {
        coreKind == .nativeAVPlayer ? avEngine.selectedAudioTrackID : mpvEngine.selectedAudioTrackID
    }

    public var selectedSubtitleTrackID: Int? {
        coreKind == .nativeAVPlayer ? avEngine.selectedSubtitleTrackID : mpvEngine.selectedSubtitleTrackID
    }

    public init(
        source: PlayableSource,
        avEngine: NativeAVPlayerEngine,
        mpvEngine: MPVUniversalEngine,
        orientationController: OrientationLockController,
        canDownload: Bool,
        onClose: @escaping () -> Void = {},
        onTogglePlayPause: @escaping () -> Void = {},
        onSkip: @escaping (Double) -> Void = { _ in },
        onSeek: @escaping (Double) -> Void = { _ in },
        onSelectSpeed: @escaping (Float) -> Void = { _ in },
        onCycleAspectMode: @escaping () -> Void = {},
        onTogglePiP: @escaping () -> Void = {},
        onToggleOrientation: @escaping () -> Void = {},
        onToggleLock: @escaping () -> Void = {},
        onSelectAudioTrack: @escaping (Int) -> Void = { _ in },
        onSelectSubtitleTrack: @escaping (Int?) -> Void = { _ in },
        onTapDownload: @escaping () -> Void = {}
    ) {
        self.source = source
        self.coreKind = source.preferredEngineType
        self.avEngine = avEngine
        self.mpvEngine = mpvEngine
        self.orientationController = orientationController
        self.canDownload = canDownload
        self.onClose = onClose
        self.onTogglePlayPause = onTogglePlayPause
        self.onSkip = onSkip
        self.onSeek = onSeek
        self.onSelectSpeed = onSelectSpeed
        self.onCycleAspectMode = onCycleAspectMode
        self.onTogglePiP = onTogglePiP
        self.onToggleOrientation = onToggleOrientation
        self.onToggleLock = onToggleLock
        self.onSelectAudioTrack = onSelectAudioTrack
        self.onSelectSubtitleTrack = onSelectSubtitleTrack
        self.onTapDownload = onTapDownload
    }
}

public struct PlayerLiquidGlassHUD: View {
    @Bindable public var viewModel: PlayerHUDViewModel

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var themeEngine = PrismThemeEngine.shared
    @State private var isDraggingSlider = false
    @State private var sliderTimeSeconds: Double = 0
    @State private var showSpeedSheet = false
    @State private var showTracksSheet = false
    @State private var hapticCounter = 0

    public init(viewModel: PlayerHUDViewModel) {
        self.viewModel = viewModel
    }

    private var bufferedFraction: Double {
        guard viewModel.durationSeconds > 0, viewModel.bufferedSeconds.isFinite else { return 0 }
        return min(max(viewModel.bufferedSeconds / viewModel.durationSeconds, 0), 1)
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        ZStack {
            if let activeIndicator = viewModel.activeIndicator {
                gestureIndicatorBadge(activeIndicator, tokens: tokens)
                    .transition(.opacity)
            }

            if viewModel.isHUDVisible {
                if viewModel.isHUDLocked {
                    lockedHUDOverlay
                } else {
                    fullHUDOverlay(tokens: tokens)
                }
            }
        }
        .sensoryFeedback(.impact(flexibility: .solid, intensity: 0.7), trigger: hapticCounter)
        .sheet(isPresented: $showSpeedSheet) {
            speedPickerSheet(tokens: tokens)
        }
        .sheet(isPresented: $showTracksSheet) {
            tracksPickerSheet(tokens: tokens)
        }
    }

    private var lockedHUDOverlay: some View {
        VStack {
            HStack {
                Spacer()
                Button {
                    hapticCounter += 1
                    viewModel.onToggleLock()
                } label: {
                    Label("Unlock", systemImage: "lock.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .playerHUDCapsuleSurface(reduceTransparency: reduceTransparency, interactive: true)
                        .contentShape(Capsule())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Unlock Controls")
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            Spacer()
        }
    }

    private func fullHUDOverlay(tokens: PrismThemeTokens) -> some View {
        ZStack {
            // Top & bottom dark gradient scrims for guaranteed contrast over bright video frames
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.black.opacity(reduceTransparency ? 0.82 : 0.65), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 120)

                Spacer()

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(reduceTransparency ? 0.86 : 0.72)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 170)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                // Top Bar (Overflow Menu sits OUTSIDE GlassEffectContainer in compact width)
                HStack(spacing: 10) {
                    GlassEffectContainer(spacing: 10) {
                        HStack(spacing: 10) {
                            Button {
                                hapticCounter += 1
                                viewModel.onClose()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 44, height: 44)
                                    .playerHUDCircleSurface(reduceTransparency: reduceTransparency, interactive: true)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Close Player")

                            Text(viewModel.source.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .playerHUDCapsuleSurface(reduceTransparency: reduceTransparency, interactive: false)
                        }
                    }

                    Spacer(minLength: 4)

                    if horizontalSizeClass == .compact {
                        compactTopBarOverflowMenu(tokens: tokens)
                    } else {
                        GlassEffectContainer(spacing: 8) {
                            expandedTopBarActions(tokens: tokens)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                Spacer()

                // Center Playback Transport Cluster
                GlassEffectContainer(spacing: 16) {
                    HStack(spacing: 24) {
                        Button {
                            hapticCounter += 1
                            viewModel.onSkip(-10)
                        } label: {
                            Image(systemName: "gobackward.10")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 52, height: 52)
                                .playerHUDCircleSurface(reduceTransparency: reduceTransparency, interactive: true)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Rewind 10 seconds")

                        Button {
                            hapticCounter += 1
                            viewModel.onTogglePlayPause()
                        } label: {
                            Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                                .font(.title.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 68, height: 68)
                                .playerHUDCircleSurface(reduceTransparency: reduceTransparency, interactive: true)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(viewModel.isPlaying ? "Pause" : "Play")

                        Button {
                            hapticCounter += 1
                            viewModel.onSkip(10)
                        } label: {
                            Image(systemName: "goforward.10")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 52, height: 52)
                                .playerHUDCircleSurface(reduceTransparency: reduceTransparency, interactive: true)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Forward 10 seconds")
                    }
                }

                Spacer()

                // Bottom Timeline & Utility Bar
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Text(Self.formatTimestamp(isDraggingSlider ? sliderTimeSeconds : viewModel.currentTimeSeconds))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(minWidth: 48, alignment: .leading)

                        Slider(
                            value: Binding(
                                get: {
                                    isDraggingSlider ? sliderTimeSeconds : viewModel.currentTimeSeconds
                                },
                                set: { newVal in
                                    sliderTimeSeconds = newVal
                                }
                            ),
                            in: 0...max(viewModel.durationSeconds, 1.0),
                            onEditingChanged: { editing in
                                isDraggingSlider = editing
                                if !editing {
                                    viewModel.onSeek(sliderTimeSeconds)
                                }
                            }
                        )
                        .tint(tokens.accent)
                        .background(alignment: .leading) {
                            GeometryReader { geo in
                                Capsule()
                                    .fill(Color.white.opacity(0.32))
                                    .frame(width: geo.size.width * CGFloat(bufferedFraction), height: 4)
                                    .frame(maxHeight: .infinity, alignment: .center)
                            }
                            .allowsHitTesting(false)
                        }
                        .accessibilityLabel("Playback Timeline")
                        .accessibilityValue(
                            "\(Self.formatTimestamp(isDraggingSlider ? sliderTimeSeconds : viewModel.currentTimeSeconds)) of \(Self.formatTimestamp(viewModel.durationSeconds))"
                        )

                        Text(Self.formatTimestamp(viewModel.durationSeconds))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.82))
                            .frame(minWidth: 48, alignment: .trailing)
                    }

                    GlassEffectContainer(spacing: 10) {
                        HStack(spacing: 10) {
                            Button {
                                hapticCounter += 1
                                showSpeedSheet = true
                            } label: {
                                Text(String(format: "%.2gx", viewModel.playbackRate))
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .playerHUDCapsuleSurface(reduceTransparency: reduceTransparency, interactive: true)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Playback Speed")
                            .accessibilityValue(String(format: "%.2g times", viewModel.playbackRate))

                            Button {
                                hapticCounter += 1
                                viewModel.onCycleAspectMode()
                            } label: {
                                Label(viewModel.aspectMode.rawValue, systemImage: "aspectratio")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 44)
                                    .playerHUDCapsuleSurface(reduceTransparency: reduceTransparency, interactive: true)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Aspect Ratio")
                            .accessibilityValue(viewModel.aspectMode.rawValue)

                            Spacer()

                            if !viewModel.audioTracks.isEmpty || !viewModel.subtitleTracks.isEmpty {
                                Button {
                                    hapticCounter += 1
                                    showTracksSheet = true
                                } label: {
                                    Label("Tracks", systemImage: "captions.bubble.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 14)
                                        .frame(minHeight: 44)
                                        .playerHUDCapsuleSurface(reduceTransparency: reduceTransparency, interactive: true)
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Audio and Subtitles")
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .playerHUDCardSurface(reduceTransparency: reduceTransparency, cornerRadius: 24)
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
        }
    }

    private func compactTopBarOverflowMenu(tokens: PrismThemeTokens) -> some View {
        Menu {
            if viewModel.isPiPSupported {
                Button {
                    hapticCounter += 1
                    viewModel.onTogglePiP()
                } label: {
                    Label("Picture in Picture", systemImage: "pip.enter")
                }
            }

            Button {
                hapticCounter += 1
                viewModel.onToggleOrientation()
            } label: {
                Label(
                    viewModel.isLandscapeLocked ? "Rotate to Portrait" : "Rotate to Landscape",
                    systemImage: viewModel.isLandscapeLocked ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate"
                )
            }

            Button {
                hapticCounter += 1
                viewModel.onToggleLock()
            } label: {
                Label("Lock Controls", systemImage: "lock.fill")
            }

            if viewModel.canDownload {
                Divider()
                Button {
                    hapticCounter += 1
                    viewModel.onTapDownload()
                } label: {
                    Label("Download Video", systemImage: "arrow.down.circle.fill")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .playerHUDCircleSurface(reduceTransparency: reduceTransparency, interactive: true)
                .contentShape(Circle())
        }
        .accessibilityLabel("More Player Options")
    }

    private func expandedTopBarActions(tokens: PrismThemeTokens) -> some View {
        HStack(spacing: 8) {
            if viewModel.isPiPSupported {
                Button {
                    hapticCounter += 1
                    viewModel.onTogglePiP()
                } label: {
                    Image(systemName: "pip.enter")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .playerHUDCircleSurface(reduceTransparency: reduceTransparency, interactive: true)
                        .contentShape(Circle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Picture in Picture")
            }

            Button {
                hapticCounter += 1
                viewModel.onToggleOrientation()
            } label: {
                Image(systemName: viewModel.isLandscapeLocked ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .playerHUDCircleSurface(reduceTransparency: reduceTransparency, interactive: true)
                    .contentShape(Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(viewModel.isLandscapeLocked ? "Rotate to Portrait" : "Rotate to Landscape")

            Button {
                hapticCounter += 1
                viewModel.onToggleLock()
            } label: {
                Image(systemName: "lock.open.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .playerHUDCircleSurface(reduceTransparency: reduceTransparency, interactive: true)
                    .contentShape(Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Lock Controls")

            if viewModel.canDownload {
                Button {
                    hapticCounter += 1
                    viewModel.onTapDownload()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.subheadline.weight(.bold))
                        Text("Download")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(tokens.accentText)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .playerHUDTintedCapsuleSurface(
                        tint: tokens.accent,
                        reduceTransparency: reduceTransparency
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Download Stream")
            }
        }
    }

    @ViewBuilder
    private func gestureIndicatorBadge(_ indicator: ActivePlayerGestureIndicator, tokens: PrismThemeTokens) -> some View {
        switch indicator {
        case .brightness(let level):
            HStack(spacing: 10) {
                Image(systemName: "sun.max.fill")
                    .foregroundStyle(.yellow)
                ProgressView(value: level)
                    .frame(width: 110)
                    .tint(.yellow)
                Text("\(Int((level * 100).rounded()))%")
                    .font(.caption.weight(.bold).monospacedDigit())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .playerHUDCapsuleSurface(reduceTransparency: reduceTransparency, interactive: false)

        case .volume(let level):
            HStack(spacing: 10) {
                Image(systemName: level <= 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(.white)
                ProgressView(value: level)
                    .frame(width: 110)
                    .tint(tokens.accent)
                Text("\(Int((level * 100).rounded()))%")
                    .font(.caption.weight(.bold).monospacedDigit())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .playerHUDCapsuleSurface(reduceTransparency: reduceTransparency, interactive: false)

        case .scrub(let target, let delta, let duration):
            VStack(spacing: 4) {
                Text("\(Self.formatTimestamp(target)) / \(Self.formatTimestamp(duration))")
                    .font(.headline.monospacedDigit())
                let sign = delta >= 0 ? "+" : "-"
                Text("\(sign)\(Self.formatTimestamp(abs(delta)))")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(tokens.accent)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .playerHUDCapsuleSurface(reduceTransparency: reduceTransparency, interactive: false)

        case .skip(let delta):
            HStack(spacing: 6) {
                Image(systemName: delta >= 0 ? "goforward.10" : "gobackward.10")
                Text("\(delta >= 0 ? "+" : "")\(delta)s")
                    .font(.headline.monospacedDigit())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .playerHUDCapsuleSurface(reduceTransparency: reduceTransparency, interactive: false)
        }
    }

    private func speedPickerSheet(tokens: PrismThemeTokens) -> some View {
        NavigationStack {
            List {
                ForEach(PlayerPlaybackSpeed.allCases) { speed in
                    Button {
                        viewModel.onSelectSpeed(speed.rawValue)
                        showSpeedSheet = false
                    } label: {
                        HStack {
                            Text(speed.label)
                                .foregroundStyle(.primary)
                            Spacer()
                            if abs(viewModel.playbackRate - speed.rawValue) < 0.01 {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(tokens.accent)
                            }
                        }
                    }
                    .prismGlassListRow()
                }
            }
            .listStyle(.insetGrouped)
            .prismThemedScrollChrome()
            .navigationTitle("Playback Speed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { showSpeedSheet = false }
                        .fontWeight(.semibold)
                }
            }
        }
        .prismThemedSheetChrome()
        .presentationDetents([.medium])
    }

    private func tracksPickerSheet(tokens: PrismThemeTokens) -> some View {
        NavigationStack {
            List {
                if !viewModel.audioTracks.isEmpty {
                    Section("Audio Tracks") {
                        ForEach(viewModel.audioTracks) { track in
                            Button {
                                viewModel.onSelectAudioTrack(track.id)
                                showTracksSheet = false
                            } label: {
                                HStack {
                                    Text(track.displayName)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if viewModel.selectedAudioTrackID == track.id {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(tokens.accent)
                                    }
                                }
                            }
                            .prismGlassListRow()
                        }
                    }
                }

                Section("Subtitles") {
                    Button {
                        viewModel.onSelectSubtitleTrack(nil)
                        showTracksSheet = false
                    } label: {
                        HStack {
                            Text("Off")
                                .foregroundStyle(.primary)
                            Spacer()
                            if viewModel.selectedSubtitleTrackID == nil {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(tokens.accent)
                            }
                        }
                    }
                    .prismGlassListRow()

                    ForEach(viewModel.subtitleTracks) { track in
                        Button {
                            viewModel.onSelectSubtitleTrack(track.id)
                            showTracksSheet = false
                        } label: {
                            HStack {
                                Text(track.displayName)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if viewModel.selectedSubtitleTrackID == track.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(tokens.accent)
                                }
                            }
                        }
                        .prismGlassListRow()
                    }
                }
            }
            .listStyle(.insetGrouped)
            .prismThemedScrollChrome()
            .navigationTitle("Audio & Subtitles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { showTracksSheet = false }
                        .fontWeight(.semibold)
                }
            }
        }
        .prismThemedSheetChrome()
        .presentationDetents([.medium, .large])
    }

    public static func formatTimestamp(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

private extension View {
    @ViewBuilder
    func playerHUDCircleSurface(reduceTransparency: Bool, interactive: Bool) -> some View {
        if reduceTransparency {
            self.background(Color.black.opacity(0.78), in: Circle())
        } else if interactive {
            self.glassEffect(.clear.interactive(), in: .circle)
        } else {
            self.glassEffect(.clear, in: .circle)
        }
    }

    @ViewBuilder
    func playerHUDCapsuleSurface(reduceTransparency: Bool, interactive: Bool) -> some View {
        if reduceTransparency {
            self.background(Color.black.opacity(0.78), in: Capsule())
        } else if interactive {
            self.glassEffect(.clear.interactive(), in: .capsule)
        } else {
            self.glassEffect(.clear, in: .capsule)
        }
    }

    @ViewBuilder
    func playerHUDTintedCapsuleSurface(tint: Color, reduceTransparency: Bool) -> some View {
        if reduceTransparency {
            self.background(tint, in: Capsule())
        } else {
            self.glassEffect(.clear.tint(tint).interactive(), in: .capsule)
        }
    }

    @ViewBuilder
    func playerHUDCardSurface(reduceTransparency: Bool, cornerRadius: CGFloat) -> some View {
        if reduceTransparency {
            self.background(
                Color.black.opacity(0.84),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
        } else {
            self.glassEffect(.clear, in: .rect(cornerRadius: cornerRadius))
        }
    }
}
