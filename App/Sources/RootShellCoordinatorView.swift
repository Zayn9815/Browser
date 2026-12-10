import AdBlockEngine
import BrowserCore
import MediaInterceptor
import ParallelDownloader
import PrismPlayer
import SwiftUI
import VaultManager

public struct RootShellCoordinatorView: View {
    private let browserStore: BrowserStore
    private let downloadStore: ParallelDownloadStore
    private let audioCenter: BackgroundAudioCenter
    @State private var selectedTab: PrismShellTab = .browser
    @State private var didWireCoordinators = false

    private struct YTDLPPickerRequest: Identifiable {
        let id = UUID()
        let url: URL
        let sessionContext: BrowserSessionContext?
    }

    @State private var activePlayerHandoff: FullscreenPlaybackHandoff?
    @State private var qualityPickerItem: InterceptedMediaItem?
    @State private var ytdlpPickerRequest: YTDLPPickerRequest?
    @State private var pendingExternalDownloadURL: URL?

    public init(
        browserStore: BrowserStore,
        downloadStore: ParallelDownloadStore,
        audioCenter: BackgroundAudioCenter = .shared
    ) {
        self.browserStore = browserStore
        self.downloadStore = downloadStore
        self.audioCenter = audioCenter
    }

    public var body: some View {
        BrowserShellView(
            store: browserStore,
            downloadStore: downloadStore,
            audioCenter: audioCenter,
            selectedTab: $selectedTab,
            onPlayVaultMedia: { fileURL, title in
                presentLocalMediaInPlayer(fileURL: fileURL, title: title)
            },
            downloadsTabContent: {
                DownloadsTabView(
                    store: downloadStore,
                    onPlayCompletedMedia: { fileURL, title in
                        presentLocalMediaInPlayer(fileURL: fileURL, title: title)
                    },
                    onDismiss: {
                        selectedTab = .browser
                    }
                )
            },
            browserOverlayContent: {
                BrowserMediaOverlayHost(
                    browserStore: browserStore,
                    downloadStore: downloadStore,
                    onPlay: { detected in
                        activePlayerHandoff = FullscreenPlaybackHandoff(
                            source: detected.asPlayableSource(),
                            startTimeSeconds: 0,
                            playbackRate: 1.0
                        )
                    },
                    onOpenYTDLPPicker: { pageURL, sessionContext in
                        ytdlpPickerRequest = YTDLPPickerRequest(url: pageURL, sessionContext: sessionContext)
                    },
                    onOpenQualityPicker: { detected in
                        qualityPickerItem = detected
                    },
                    onTriggerDirectDownload: { detected in
                        triggerMediaDownload(item: detected, selectedVariant: nil)
                    }
                )
            }
        )
        .onAppear {
            guard !didWireCoordinators else { return }
            didWireCoordinators = true
            browserStore.downloadCoordinator = downloadStore
            browserStore.mediaInterceptor.onFullscreenHandoff = { handoff in
                activePlayerHandoff = handoff
            }
            browserStore.onOpenYTDLPPicker = { url, ctx in
                ytdlpPickerRequest = YTDLPPickerRequest(url: url, sessionContext: ctx)
            }
        }
        .fullScreenCover(item: $activePlayerHandoff) { handoff in
            PrismPlayerView(
                source: handoff.source,
                initialStartSeconds: handoff.startTimeSeconds,
                initialPlaybackRate: handoff.playbackRate,
                autoLockLandscape: browserStore.settings.autoLockLandscapeInPlayer,
                onDismiss: {
                    activePlayerHandoff = nil
                },
                onRequestDownload: { source in
                    handleInPlayerDownloadTap(source)
                }
            )
        }
        .sheet(item: $ytdlpPickerRequest) { req in
            YTDLPQualityPickerSheet(
                url: req.url,
                sessionContext: req.sessionContext,
                downloadStore: downloadStore,
                onDownloadStarted: { message in
                    browserStore.showToast(message)
                }
            )
        }
        .sheet(item: $qualityPickerItem) { item in
            StreamQualityPickerSheet(
                item: item,
                onSelectDownload: { selectedItem, variant in
                    triggerMediaDownload(item: selectedItem, selectedVariant: variant)
                },
                onSelectPlay: { selectedItem, variant in
                    let finalURL = variant?.url ?? selectedItem.streamURL
                    let playSource = PlayableSource.remoteStream(
                        id: UUID(),
                        url: finalURL,
                        title: selectedItem.title,
                        mimeType: selectedItem.mimeType,
                        sessionContext: selectedItem.sessionContext,
                        variants: selectedItem.variants
                    )
                    let handoff = FullscreenPlaybackHandoff(
                        source: playSource,
                        startTimeSeconds: 0,
                        playbackRate: 1.0
                    )
                    // Dismiss the quality picker sheet before presenting fullScreenCover to avoid
                    // simultaneous modal presentation conflicts in UIKit.
                    qualityPickerItem = nil
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(280))
                        activePlayerHandoff = handoff
                    }
                }
            )
        }
        .alert(
            "Start External Download?",
            isPresented: Binding(
                get: { pendingExternalDownloadURL != nil },
                set: { if !$0 { pendingExternalDownloadURL = nil } }
            ),
            presenting: pendingExternalDownloadURL
        ) { targetURL in
            Button("Download") {
                pendingExternalDownloadURL = nil
                enqueueConfirmedExternalDownload(targetURL)
            }
            Button("Cancel", role: .cancel) {
                pendingExternalDownloadURL = nil
            }
        } message: { targetURL in
            Text("PrismDM received a link from another app to download from \(targetURL.host ?? targetURL.absoluteString):\n\n\(targetURL.absoluteString)")
        }
        .onOpenURL { incomingURL in
            handleIncomingURL(incomingURL)
        }
    }

    private func presentLocalMediaInPlayer(fileURL: URL, title: String) {
        let source = PlayableSource.vaultFile(
            id: UUID(),
            fileURL: fileURL,
            title: title,
            resumeSeconds: 0
        )
        activePlayerHandoff = FullscreenPlaybackHandoff(
            source: source,
            startTimeSeconds: 0,
            playbackRate: 1.0
        )
    }

    private func handleInPlayerDownloadTap(_ source: PlayableSource) {
        guard case .remoteStream(_, let url, let title, let mimeType, let session, let variants) = source else {
            return
        }
        let hint: InterceptedContainerHint = {
            let ext = url.pathExtension.lowercased()
            if ext == "m3u8" || (mimeType?.lowercased().contains("mpegurl") == true) { return .m3u8 }
            if ext == "mpd" || (mimeType?.lowercased().contains("dash+xml") == true) { return .mpd }
            if ext == "webm" { return .webm }
            return .mp4
        }()
        let item = InterceptedMediaItem(
            candidateId: url.absoluteString,
            streamURL: url,
            containerHint: hint,
            mimeType: mimeType,
            title: title,
            pageReferer: session.pageReferer,
            frameOrigin: session.origin,
            isDRMProtected: false,
            sessionContext: session,
            variants: variants
        )

        if hint == .m3u8 {
            activePlayerHandoff = nil
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(320))
                qualityPickerItem = item
            }
        } else {
            triggerMediaDownload(item: item, selectedVariant: nil)
        }
    }

    private func triggerMediaDownload(item: InterceptedMediaItem, selectedVariant: HLSStreamVariant?) {
        let targetURL = selectedVariant?.url ?? item.streamURL
        let variantTitle = selectedVariant.map { "\(item.title) (\($0.displayLabel))" } ?? item.title

        Task { @MainActor in
            do {
                if item.containerHint.requiresHLSMuxer {
                    _ = try await downloadStore.enqueueHLSStreamMux(
                        manifestURL: targetURL,
                        variantTitle: variantTitle,
                        sessionContext: item.sessionContext
                    )
                } else {
                    _ = try await downloadStore.enqueueHTTPDownload(
                        url: targetURL,
                        sessionContext: item.sessionContext,
                        preferredEngine: nil,
                        connectionLimit: nil,
                        bandwidthLimitBytesPerSec: nil
                    )
                }
                browserStore.showToast("Downloading \(variantTitle)…")
            } catch {
                browserStore.showToast("Download error: \(error.localizedDescription)")
            }
        }
    }

    private func enqueueConfirmedExternalDownload(_ parsed: URL) {
        selectedTab = .downloads
        Task { @MainActor in
            let lower = parsed.absoluteString.lowercased()
            if lower.contains(".m3u8") || lower.contains(".mpd") {
                _ = try? await downloadStore.enqueueHLSStreamMux(
                    manifestURL: parsed,
                    variantTitle: nil,
                    sessionContext: nil
                )
            } else {
                _ = try? await downloadStore.enqueueHTTPDownload(
                    url: parsed,
                    sessionContext: nil,
                    preferredEngine: nil,
                    connectionLimit: nil,
                    bandwidthLimitBytesPerSec: nil
                )
            }
        }
    }

    private func isValidWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        return true
    }

    private func handleIncomingURL(_ url: URL) {
        if url.isFileURL {
            handleIncomingDocumentURL(url)
            return
        }

        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "http" || scheme == "https" {
            guard isValidWebURL(url) else { return }
            selectedTab = .browser
            browserStore.createTab(url: url, isIncognito: false, activate: true)
            return
        }

        if scheme == "prismdm",
           let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let rawTarget = components.queryItems?.first(where: { $0.name == "url" })?.value,
           let parsed = URL(string: rawTarget),
           isValidWebURL(parsed) {
            let action = (url.host ?? "").lowercased()
            if action == "download" {
                pendingExternalDownloadURL = parsed
            } else if action == "install-extension" {
                selectedTab = .browser
                browserStore.presentSheet(.extensionInstallReview(parsed))
            } else {
                selectedTab = .browser
                browserStore.createTab(url: parsed, isIncognito: false, activate: true)
            }
        }
    }

    private func isExtensionPackageURL(_ fileURL: URL) -> Bool {
        let lowerName = fileURL.lastPathComponent.lowercased()
        return lowerName.hasSuffix(".user.js")
            || lowerName.hasSuffix(".crx")
            || lowerName.hasSuffix(".prismext")
    }

    private func stageExtensionPackageForReview(from fileURL: URL) -> URL? {
        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("ExtensionInstallStaging", isDirectory: true)
        try? fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        let stagedURL = stagingDir.appendingPathComponent("\(UUID().uuidString)-\(fileURL.lastPathComponent)")
        do {
            if fm.fileExists(atPath: stagedURL.path) {
                try fm.removeItem(at: stagedURL)
            }
            try fm.copyItem(at: fileURL, to: stagedURL)
            return stagedURL
        } catch {
            return nil
        }
    }

    private func handleIncomingDocumentURL(_ fileURL: URL) {
        let accessed = fileURL.startAccessingSecurityScopedResource()
        if isExtensionPackageURL(fileURL) {
            let stagedURL = stageExtensionPackageForReview(from: fileURL) ?? fileURL
            if accessed { fileURL.stopAccessingSecurityScopedResource() }
            selectedTab = .browser
            browserStore.presentSheet(.extensionInstallReview(stagedURL))
            return
        }

        let kind = VaultMediaKind.infer(fromFileExtension: fileURL.pathExtension)

        Task { @MainActor in
            defer {
                if accessed { fileURL.stopAccessingSecurityScopedResource() }
            }
            if let finalURL = try? await VaultFileService.shared.importExternalFile(
                from: fileURL,
                preferredFilename: fileURL.lastPathComponent,
                intoFolderRelativePath: "",
                isPrivate: false,
                deleteSourceIfTemporary: false
            ) {
                let displayName = finalURL.lastPathComponent
                if kind == .video || kind == .audio {
                    presentLocalMediaInPlayer(fileURL: finalURL, title: displayName)
                } else {
                    selectedTab = .vault
                    browserStore.showToast("Imported \(displayName) to Vault")
                }
            }
        }
    }
}

/// Isolated subview so mediaInterceptor / activeTabID updates only re-render the floating pill
/// rather than invalidating RootShellCoordinatorView or the full BrowserShellView hierarchy.
private struct BrowserMediaOverlayHost: View {
    let browserStore: BrowserStore
    let downloadStore: ParallelDownloadStore
    let onPlay: @MainActor (InterceptedMediaItem) -> Void
    let onOpenYTDLPPicker: @MainActor (URL, BrowserSessionContext?) -> Void
    let onOpenQualityPicker: @MainActor (InterceptedMediaItem) -> Void
    let onTriggerDirectDownload: @MainActor (InterceptedMediaItem) -> Void

    var body: some View {
        if let detected = browserStore.mediaInterceptor.activeCandidate(for: browserStore.activeTabID) {
            FloatingMediaPillView(
                item: detected,
                onPlay: {
                    onPlay(detected)
                },
                onDownload: {
                    if let pageURL = browserStore.activeTab.currentURL,
                       (downloadStore.defaultDownloaderMode == .ytdlpUniversal
                        || (downloadStore.defaultDownloaderMode == .smartHybrid && YTDLPURLMatcher.shouldPreferYTDLP(for: pageURL))) {
                        onOpenYTDLPPicker(pageURL, detected.sessionContext)
                    } else if detected.containerHint == .m3u8 {
                        onOpenQualityPicker(detected)
                    } else {
                        onTriggerDirectDownload(detected)
                    }
                },
                onDismiss: {
                    withAnimation(.snappy) {
                        browserStore.mediaInterceptor.dismissCandidate(detected, for: browserStore.activeTabID)
                    }
                }
            )
            .padding(.horizontal, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
