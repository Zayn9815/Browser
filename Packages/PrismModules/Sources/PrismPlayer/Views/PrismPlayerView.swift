import ParallelDownloader
import SwiftUI
import UIKit

/// UIHostingController subclass guaranteeing auto-hidden Status Bar & Home Indicator during playback.
public final class PlayerContainerViewController<Content: View>: UIHostingController<Content> {
    public var statusBarHidden: Bool = true {
        didSet {
            if oldValue != statusBarHidden {
                setNeedsStatusBarAppearanceUpdate()
            }
        }
    }

    public var homeIndicatorAutoHidden: Bool = true {
        didSet {
            if oldValue != homeIndicatorAutoHidden {
                setNeedsUpdateOfHomeIndicatorAutoHidden()
            }
        }
    }

    public override var prefersStatusBarHidden: Bool {
        statusBarHidden
    }

    public override var prefersHomeIndicatorAutoHidden: Bool {
        homeIndicatorAutoHidden
    }

    public override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation {
        .fade
    }
}

/// Public entry point wrapping the Liquid Glass video player in `PlayerContainerViewController`.
public struct PrismPlayerView: UIViewControllerRepresentable {
    public let source: PlayableSource
    public let initialStartSeconds: Double
    public let initialPlaybackRate: Float
    public let autoLockLandscape: Bool
    public let onDismiss: @MainActor () -> Void
    public let onRequestDownload: (@MainActor (PlayableSource) -> Void)?

    public init(
        source: PlayableSource,
        initialStartSeconds: Double = 0,
        initialPlaybackRate: Float = 1.0,
        autoLockLandscape: Bool = false,
        onDismiss: @escaping @MainActor () -> Void,
        onRequestDownload: (@MainActor (PlayableSource) -> Void)? = nil
    ) {
        self.source = source
        self.initialStartSeconds = initialStartSeconds
        self.initialPlaybackRate = initialPlaybackRate
        self.autoLockLandscape = autoLockLandscape
        self.onDismiss = onDismiss
        self.onRequestDownload = onRequestDownload
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeUIViewController(context: Context) -> PlayerContainerViewController<PrismPlayerCanvasView> {
        let controller = PlayerContainerViewController(
            rootView: PrismPlayerCanvasView(
                source: source,
                initialStartSeconds: initialStartSeconds,
                initialPlaybackRate: initialPlaybackRate,
                autoLockLandscape: autoLockLandscape,
                onHUDChromeStateChanged: { [weak coordinator = context.coordinator] hudVisible, playing in
                    coordinator?.controller?.statusBarHidden = !hudVisible
                    coordinator?.controller?.homeIndicatorAutoHidden = playing || !hudVisible
                },
                onDismiss: onDismiss,
                onRequestDownload: onRequestDownload
            )
        )
        controller.view.backgroundColor = .black
        controller.statusBarHidden = false
        controller.homeIndicatorAutoHidden = true
        context.coordinator.controller = controller
        return controller
    }

    public func updateUIViewController(
        _ uiViewController: PlayerContainerViewController<PrismPlayerCanvasView>,
        context: Context
    ) {}

    @MainActor
    public final class Coordinator {
        weak var controller: PlayerContainerViewController<PrismPlayerCanvasView>?
    }
}

public struct PrismPlayerCanvasView: View {
    private let source: PlayableSource
    private let initialStartSeconds: Double
    private let initialPlaybackRate: Float
    private let autoLockLandscape: Bool
    private let onHUDChromeStateChanged: @MainActor (Bool, Bool) -> Void
    private let onDismiss: @MainActor () -> Void
    private let onRequestDownload: (@MainActor (PlayableSource) -> Void)?

    @State private var avEngine: NativeAVPlayerEngine
    @State private var mpvEngine: MPVUniversalEngine
    @State private var orientationController: OrientationLockController
    @State private var brightnessVolumeController = BrightnessAndVolumeController()
    @State private var hudViewModel: PlayerHUDViewModel

    @State private var loadErrorMessage: String?
    @State private var hudAutoHideTask: Task<Void, Never>?
    @State private var hasCleanedUp = false

    private var activeCoreKind: PlaybackCoreKind {
        source.preferredEngineType
    }

    private var activeIsPlaying: Bool {
        hudViewModel.isPlaying
    }

    private var activeCurrentTime: Double {
        hudViewModel.currentTimeSeconds
    }

    private var activeDuration: Double {
        hudViewModel.durationSeconds
    }

    public init(
        source: PlayableSource,
        initialStartSeconds: Double = 0,
        initialPlaybackRate: Float = 1.0,
        autoLockLandscape: Bool = false,
        onHUDChromeStateChanged: @escaping @MainActor (Bool, Bool) -> Void,
        onDismiss: @escaping @MainActor () -> Void,
        onRequestDownload: (@MainActor (PlayableSource) -> Void)? = nil
    ) {
        self.source = source
        self.initialStartSeconds = initialStartSeconds
        self.initialPlaybackRate = initialPlaybackRate
        self.autoLockLandscape = autoLockLandscape
        self.onHUDChromeStateChanged = onHUDChromeStateChanged
        self.onDismiss = onDismiss
        self.onRequestDownload = onRequestDownload

        let av = NativeAVPlayerEngine()
        let mpv = MPVUniversalEngine()
        let orientation = OrientationLockController.shared
        let canDownload: Bool = {
            if case .remoteStream = source { return onRequestDownload != nil }
            return false
        }()

        self._avEngine = State(initialValue: av)
        self._mpvEngine = State(initialValue: mpv)
        self._orientationController = State(initialValue: orientation)
        self._hudViewModel = State(
            initialValue: PlayerHUDViewModel(
                source: source,
                avEngine: av,
                mpvEngine: mpv,
                orientationController: orientation,
                canDownload: canDownload
            )
        )
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Offscreen 1x1 MPVolumeView to suppress system volume HUD during right-edge drags
            HiddenSystemVolumeBridge(controller: brightnessVolumeController)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)

            Group {
                if activeCoreKind == .nativeAVPlayer {
                    AVPlayerSurfaceRepresentable(engine: avEngine)
                } else {
                    MPVMetalSurfaceRepresentable(engine: mpvEngine)
                }
            }
            .ignoresSafeArea()

            PlayerGestureCanvas(
                isHUDLocked: hudViewModel.isHUDLocked,
                currentTimeSeconds: activeCurrentTime,
                durationSeconds: activeDuration,
                brightnessVolumeController: brightnessVolumeController,
                activeIndicator: $hudViewModel.activeIndicator,
                onSingleTap: {
                    withAnimation(.easeInOut(duration: 0.20)) {
                        hudViewModel.isHUDVisible.toggle()
                    }
                    onHUDChromeStateChanged(hudViewModel.isHUDVisible, activeIsPlaying)
                    if hudViewModel.isHUDVisible {
                        scheduleHUDAutoHide()
                    }
                },
                onTogglePlayPause: {
                    togglePlayPause()
                },
                onSkip: { delta in
                    Task { await skip(by: delta) }
                },
                onScrubCommit: { target in
                    Task { await seek(to: target, accurate: true) }
                }
            )
            .ignoresSafeArea()

            if let error = loadErrorMessage ?? (activeCoreKind == .nativeAVPlayer ? avEngine.errorMessage : mpvEngine.errorMessage) {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    Button("Close") {
                        closePlayer()
                    }
                    .buttonStyle(.glass)
                }
                .padding(24)
                .glassEffect(.clear, in: .rect(cornerRadius: 24))
                .padding(.horizontal, 24)
            }

            PlayerLiquidGlassHUD(viewModel: hudViewModel)
        }
        .task {
            wireHUDCallbacks()
            brightnessVolumeController.beginSession()
            orientationController.beginPlayerSession(autoLockLandscape: autoLockLandscape)
            onHUDChromeStateChanged(hudViewModel.isHUDVisible, true)
            await startPlayback()
            scheduleHUDAutoHide()
        }
        .onDisappear {
            cleanupSession()
        }
        .onChange(of: activeIsPlaying) { _, playing in
            onHUDChromeStateChanged(hudViewModel.isHUDVisible, playing)
        }
    }

    private func wireHUDCallbacks() {
        hudViewModel.onClose = { closePlayer() }
        hudViewModel.onTogglePlayPause = { togglePlayPause() }
        hudViewModel.onSkip = { delta in Task { await skip(by: delta) } }
        hudViewModel.onSeek = { seconds in Task { await seek(to: seconds, accurate: true) } }
        hudViewModel.onSelectSpeed = { rate in
            if activeCoreKind == .nativeAVPlayer {
                avEngine.playbackRate = rate
            } else {
                mpvEngine.playbackRate = rate
            }
            scheduleHUDAutoHide()
        }
        hudViewModel.onCycleAspectMode = {
            let all = PlayerAspectMode.allCases
            let next = all[((all.firstIndex(of: hudViewModel.aspectMode) ?? 0) + 1) % all.count]
            if activeCoreKind == .nativeAVPlayer {
                avEngine.aspectMode = next
            } else {
                mpvEngine.aspectMode = next
            }
            scheduleHUDAutoHide()
        }
        hudViewModel.onTogglePiP = {
            avEngine.togglePictureInPicture()
        }
        hudViewModel.onToggleOrientation = {
            orientationController.toggleOrientation()
            scheduleHUDAutoHide()
        }
        hudViewModel.onToggleLock = {
            withAnimation(.snappy) {
                hudViewModel.isHUDLocked.toggle()
            }
            scheduleHUDAutoHide()
        }
        hudViewModel.onSelectAudioTrack = { id in
            if activeCoreKind == .nativeAVPlayer {
                avEngine.selectAudioTrack(id)
            } else {
                mpvEngine.selectAudioTrack(id)
            }
        }
        hudViewModel.onSelectSubtitleTrack = { id in
            if activeCoreKind == .nativeAVPlayer {
                avEngine.selectSubtitleTrack(id)
            } else {
                mpvEngine.selectSubtitleTrack(id)
            }
        }
        hudViewModel.onTapDownload = {
            onRequestDownload?(source)
        }
    }

    private func startPlayback() async {
        do {
            if activeCoreKind == .nativeAVPlayer {
                avEngine.playbackRate = initialPlaybackRate
                try await avEngine.load(source)
                if initialStartSeconds > 0.5 {
                    await avEngine.seek(to: initialStartSeconds, accurate: true)
                }
            } else {
                mpvEngine.playbackRate = initialPlaybackRate
                try await mpvEngine.load(source)
                if initialStartSeconds > 0.5 {
                    await mpvEngine.seek(to: initialStartSeconds, accurate: true)
                }
            }
        } catch {
            loadErrorMessage = error.localizedDescription
        }
    }

    private func togglePlayPause() {
        if activeCoreKind == .nativeAVPlayer {
            activeIsPlaying ? avEngine.pause() : avEngine.play()
        } else {
            activeIsPlaying ? mpvEngine.pause() : mpvEngine.play()
        }
        scheduleHUDAutoHide()
    }

    private func skip(by delta: Double) async {
        if activeCoreKind == .nativeAVPlayer {
            await avEngine.skip(by: delta)
        } else {
            await mpvEngine.skip(by: delta)
        }
        scheduleHUDAutoHide()
    }

    private func seek(to seconds: Double, accurate: Bool) async {
        if activeCoreKind == .nativeAVPlayer {
            await avEngine.seek(to: seconds, accurate: accurate)
        } else {
            await mpvEngine.seek(to: seconds, accurate: accurate)
        }
        scheduleHUDAutoHide()
    }

    private func scheduleHUDAutoHide() {
        hudAutoHideTask?.cancel()
        hudAutoHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4.0))
            guard !Task.isCancelled, activeIsPlaying else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                hudViewModel.isHUDVisible = false
            }
            onHUDChromeStateChanged(false, activeIsPlaying)
        }
    }

    private func closePlayer() {
        cleanupSession()
        onDismiss()
    }

    private func cleanupSession() {
        guard !hasCleanedUp else { return }
        hasCleanedUp = true
        hudAutoHideTask?.cancel()
        hudAutoHideTask = nil
        avEngine.teardown()
        mpvEngine.teardown()
        brightnessVolumeController.endSession()
        orientationController.endPlayerSession()
    }
}
