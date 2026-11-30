import Foundation
import Observation
import ParallelDownloader
import PrismPlayer
import WebKit

public struct FullscreenPlaybackHandoff: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let source: PlayableSource
    public let startTimeSeconds: Double
    public let playbackRate: Float

    public init(
        id: UUID = UUID(),
        source: PlayableSource,
        startTimeSeconds: Double,
        playbackRate: Float
    ) {
        self.id = id
        self.source = source
        self.startTimeSeconds = startTimeSeconds
        self.playbackRate = playbackRate
    }
}

@Observable
@MainActor
public final class MediaInterceptorCoordinator: PrismScriptMessageHandling {
    public private(set) var candidatesByTab: [UUID: [InterceptedMediaItem]] = [:]
    public private(set) var drmBlockedTabs: Set<UUID> = []
    public private(set) var drmBlockedOriginsByTab: [UUID: Set<String>] = [:]
    public var isEnabled: Bool = true

    public var pendingQualityPickerItem: InterceptedMediaItem?
    public var onFullscreenHandoff: (@MainActor (FullscreenPlaybackHandoff) -> Void)?
    public var onRequestDownload: (@MainActor (InterceptedMediaItem, HLSStreamVariant?) -> Void)?

    private var correlatorsByTab: [UUID: BlobStreamCorrelator] = [:]
    private var tabEpoch: [UUID: UInt64] = [:]

    public init() {}

    public static func makeMediaSnifferUserScript() -> WKUserScript? {
        guard let url = Bundle.module.url(forResource: "MediaSniffer.user", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        return WKUserScript(
            source: source,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        )
    }

    public func attach(to userContentController: WKUserContentController, tabID: UUID) {
        if let script = Self.makeMediaSnifferUserScript() {
            userContentController.addUserScript(script)
        }
        userContentController.removeScriptMessageHandler(
            forName: MediaInterceptorBridgeInfo.messageHandlerName,
            contentWorld: .page
        )
        let weakHandler = WeakScriptMessageHandler(tabID: tabID, delegate: self)
        userContentController.add(
            weakHandler,
            contentWorld: .page,
            name: MediaInterceptorBridgeInfo.messageHandlerName
        )
    }

    public func clearTab(_ tabID: UUID) {
        tabEpoch[tabID, default: 0] &+= 1
        candidatesByTab.removeValue(forKey: tabID)
        drmBlockedTabs.remove(tabID)
        drmBlockedOriginsByTab.removeValue(forKey: tabID)
        correlatorsByTab.removeValue(forKey: tabID)
    }

    public func currentEpoch(for tabID: UUID) -> UInt64 {
        tabEpoch[tabID] ?? 0
    }

    public func isFrameOriginDRMBlocked(_ frameOrigin: String, for tabID: UUID) -> Bool {
        let key = normalizedOrigin(frameOrigin)
        return drmBlockedOriginsByTab[tabID]?.contains(key) == true
    }

    public func activeCandidate(for tabID: UUID) -> InterceptedMediaItem? {
        allCandidates(for: tabID).last
    }

    public func dismissCandidate(_ candidate: InterceptedMediaItem, for tabID: UUID) {
        candidatesByTab[tabID]?.removeAll {
            $0.id == candidate.id || $0.streamURL == candidate.streamURL
        }
    }

    public func allCandidates(for tabID: UUID) -> [InterceptedMediaItem] {
        guard isEnabled else { return [] }
        let blockedOrigins = drmBlockedOriginsByTab[tabID] ?? []
        return (candidatesByTab[tabID] ?? []).filter { item in
            guard !item.isDRMProtected else { return false }
            let key = normalizedOrigin(item.frameOrigin)
            return !blockedOrigins.contains(key)
        }
    }

    // MARK: - PrismScriptMessageHandling

    public func handleScriptMessage(_ message: WKScriptMessage, for tabID: UUID) {
        guard isEnabled,
              message.name == MediaInterceptorBridgeInfo.messageHandlerName,
              let envelope = decodeValidatedEnvelope(from: message.body) else {
            return
        }

        let webView = message.webView
        let frameInfo = message.frameInfo
        let frameOrigin = envelope.frameOrigin ?? originString(from: frameInfo.request.url) ?? ""
        let pageReferer = envelope.pageReferer.flatMap(URL.init(string:)) ?? webView?.url ?? frameInfo.request.url
        let pageTitle = nonEmpty(envelope.pageTitle) ?? nonEmpty(webView?.title) ?? pageReferer?.host ?? "Stream"

        switch envelope.event {
        case .drmStreamDetected:
            markOriginDRMBlocked(frameOrigin, for: tabID)

        case .mediaCandidateDetected:
            if envelope.payload.isDRMProtected == true || isFrameOriginDRMBlocked(frameOrigin, for: tabID) {
                return
            }
            guard let rawURL = envelope.payload.streamUrl,
                  let streamURL = validatedHTTPURL(rawURL) else {
                return
            }
            let hint = parseHint(envelope.payload.containerHint, url: streamURL)
            if hint == .m3u8 || hint == .mpd {
                var correlator = correlatorsByTab[tabID] ?? BlobStreamCorrelator()
                correlator.recordManifest(url: streamURL, containerHint: hint, frameOrigin: frameOrigin)
                correlatorsByTab[tabID] = correlator
            }

            let capturedEpoch = tabEpoch[tabID] ?? 0
            Task { @MainActor [weak self, weak webView] in
                guard let self else { return }
                let session = await self.snapshotSessionContext(
                    webView: webView,
                    targetURL: streamURL,
                    pageReferer: pageReferer,
                    frameOrigin: frameOrigin,
                    mimeType: envelope.payload.mimeType,
                    suggestedTitle: pageTitle
                )
                guard (self.tabEpoch[tabID] ?? 0) == capturedEpoch,
                      !self.isFrameOriginDRMBlocked(frameOrigin, for: tabID) else {
                    return
                }
                let item = InterceptedMediaItem(
                    candidateId: envelope.payload.candidateId ?? streamURL.absoluteString,
                    streamURL: streamURL,
                    containerHint: hint,
                    mimeType: envelope.payload.mimeType,
                    title: pageTitle,
                    pageReferer: pageReferer,
                    frameOrigin: frameOrigin,
                    isDRMProtected: false,
                    videoWidth: envelope.payload.videoWidth,
                    videoHeight: envelope.payload.videoHeight,
                    durationSeconds: envelope.payload.durationSeconds,
                    sessionContext: session
                )
                self.upsertCandidate(item, for: tabID)
            }

        case .blobSourceAttached:
            var correlator = correlatorsByTab[tabID] ?? BlobStreamCorrelator()
            let hasDRM = (envelope.payload.hasMediaKeys == true) || (envelope.payload.isDRMProtected == true)
            guard !isFrameOriginDRMBlocked(frameOrigin, for: tabID),
                  let correlated = correlator.correlateBlob(
                    frameOrigin: frameOrigin,
                    recentNetworkManifests: envelope.payload.recentNetworkManifests ?? [],
                    hasMediaKeys: hasDRM
                  ) else {
                correlatorsByTab[tabID] = correlator
                if hasDRM {
                    markOriginDRMBlocked(frameOrigin, for: tabID)
                }
                return
            }
            correlatorsByTab[tabID] = correlator

            let capturedEpoch = tabEpoch[tabID] ?? 0
            Task { @MainActor [weak self, weak webView] in
                guard let self else { return }
                let session = await self.snapshotSessionContext(
                    webView: webView,
                    targetURL: correlated.url,
                    pageReferer: pageReferer,
                    frameOrigin: frameOrigin,
                    mimeType: correlated.containerHint == .m3u8 ? "application/vnd.apple.mpegurl" : "application/dash+xml",
                    suggestedTitle: pageTitle
                )
                guard (self.tabEpoch[tabID] ?? 0) == capturedEpoch,
                      !self.isFrameOriginDRMBlocked(frameOrigin, for: tabID) else {
                    return
                }
                let item = InterceptedMediaItem(
                    candidateId: envelope.payload.videoElementId ?? correlated.url.absoluteString,
                    streamURL: correlated.url,
                    containerHint: correlated.containerHint,
                    mimeType: correlated.containerHint == .m3u8 ? "application/vnd.apple.mpegurl" : "application/dash+xml",
                    title: pageTitle,
                    pageReferer: pageReferer,
                    frameOrigin: frameOrigin,
                    isDRMProtected: false,
                    videoWidth: envelope.payload.videoWidth,
                    videoHeight: envelope.payload.videoHeight,
                    durationSeconds: envelope.payload.durationSeconds,
                    sessionContext: session
                )
                self.upsertCandidate(item, for: tabID)
            }

        case .fullscreenIntercepted:
            guard envelope.payload.isDRMProtected != true,
                  !isFrameOriginDRMBlocked(frameOrigin, for: tabID) else {
                return
            }
            let rawStream = envelope.payload.resolvedStreamUrl ?? activeCandidate(for: tabID)?.streamURL.absoluteString
            guard let rawStream, let streamURL = validatedHTTPURL(rawStream) else { return }

            let videoElementId = envelope.payload.videoElementId ?? ""
            let startTime = max(0, envelope.payload.currentTimeSeconds ?? 0)
            let rate = Float(envelope.payload.playbackRate ?? 1.0)
            let hint = parseHint(envelope.payload.containerHint, url: streamURL)

            // Pause underlying webpage video inside its exact frame in .page world using safe argument binding
            if let webView {
                webView.callAsyncJavaScript(
                    "if (window.__prismPauseInterceptedVideo) { window.__prismPauseInterceptedVideo(videoElementId); }",
                    arguments: ["videoElementId": videoElementId],
                    in: frameInfo,
                    in: .page
                ) { _ in }
            }

            let capturedEpoch = tabEpoch[tabID] ?? 0
            Task { @MainActor [weak self, weak webView] in
                guard let self else { return }
                let session = await self.snapshotSessionContext(
                    webView: webView,
                    targetURL: streamURL,
                    pageReferer: pageReferer,
                    frameOrigin: frameOrigin,
                    mimeType: envelope.payload.mimeType,
                    suggestedTitle: pageTitle
                )
                guard (self.tabEpoch[tabID] ?? 0) == capturedEpoch,
                      !self.isFrameOriginDRMBlocked(frameOrigin, for: tabID) else {
                    return
                }
                let item = InterceptedMediaItem(
                    candidateId: videoElementId.isEmpty ? streamURL.absoluteString : videoElementId,
                    streamURL: streamURL,
                    containerHint: hint,
                    mimeType: envelope.payload.mimeType,
                    title: pageTitle,
                    pageReferer: pageReferer,
                    frameOrigin: frameOrigin,
                    isDRMProtected: false,
                    videoWidth: envelope.payload.videoWidth,
                    videoHeight: envelope.payload.videoHeight,
                    durationSeconds: envelope.payload.durationSeconds,
                    sessionContext: session
                )
                self.upsertCandidate(item, for: tabID)
                self.onFullscreenHandoff?(
                    FullscreenPlaybackHandoff(
                        source: item.asPlayableSource(),
                        startTimeSeconds: startTime,
                        playbackRate: rate > 0 ? rate : 1.0
                    )
                )
            }

        case .videoPlaybackState:
            if envelope.payload.isDRMProtected == true {
                markOriginDRMBlocked(frameOrigin, for: tabID)
            }
        }
    }

    // MARK: - Private Validation & Session Capture

    private func markOriginDRMBlocked(_ frameOrigin: String, for tabID: UUID) {
        let key = normalizedOrigin(frameOrigin)
        var correlator = correlatorsByTab[tabID] ?? BlobStreamCorrelator()
        correlator.markFrameOriginDRMProtected(frameOrigin)
        correlatorsByTab[tabID] = correlator
        drmBlockedOriginsByTab[tabID, default: []].insert(key)
        candidatesByTab[tabID]?.removeAll { normalizedOrigin($0.frameOrigin) == key }
    }

    private func normalizedOrigin(_ raw: String?) -> String {
        (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func decodeValidatedEnvelope(from body: Any) -> MediaBridgeEnvelope? {
        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body),
              data.count <= MediaBridgeEnvelope.maxPayloadBytes,
              let envelope = try? JSONDecoder().decode(MediaBridgeEnvelope.self, from: data),
              envelope.schemaVersion == MediaBridgeEnvelope.currentSchemaVersion else {
            return nil
        }
        return envelope
    }

    private func snapshotSessionContext(
        webView: WKWebView?,
        targetURL: URL,
        pageReferer: URL?,
        frameOrigin: String,
        mimeType: String?,
        suggestedTitle: String
    ) async -> BrowserSessionContext {
        let isIncognito = webView.map { !$0.configuration.websiteDataStore.isPersistent } ?? false
        let userAgent = webView?.customUserAgent
        let rawCookies: [HTTPCookie]
        if let store = webView?.configuration.websiteDataStore.httpCookieStore {
            rawCookies = await store.allCookies()
        } else {
            rawCookies = []
        }
        let matching = rawCookies
            .map(BrowserCookieSnapshot.init(httpCookie:))
            .filter { $0.matches(url: targetURL) }

        let safeOrigin = frameOrigin.lowercased().hasPrefix("http") ? frameOrigin : originString(from: pageReferer)
        let ext = targetURL.pathExtension.lowercased()
        let filenameExt = ["mp4", "m3u8", "mpd", "webm", "mov", "mkv"].contains(ext) ? ext : "mp4"
        let cleanStem = suggestedTitle.replacingOccurrences(of: "/", with: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        let suggestedFilename = "\(cleanStem.isEmpty ? "Video" : cleanStem).\(filenameExt == "m3u8" ? "mp4" : filenameExt)"

        return BrowserSessionContext(
            cookies: matching,
            userAgent: userAgent,
            pageReferer: pageReferer,
            origin: safeOrigin,
            mimeType: mimeType,
            suggestedFilename: suggestedFilename,
            isIncognito: isIncognito
        )
    }

    private func upsertCandidate(_ item: InterceptedMediaItem, for tabID: UUID) {
        var list = candidatesByTab[tabID] ?? []
        list.removeAll { $0.streamURL == item.streamURL }
        list.append(item)
        if list.count > 12 {
            list.removeFirst(list.count - 12)
        }
        candidatesByTab[tabID] = list
    }

    private func validatedHTTPURL(_ raw: String) -> URL? {
        guard raw.utf8.count <= 4096,
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return nil
        }
        return url
    }

    private func parseHint(_ raw: String?, url: URL) -> InterceptedContainerHint {
        if let raw, let hint = InterceptedContainerHint(rawValue: raw.lowercased()) {
            return hint
        }
        let ext = url.pathExtension.lowercased()
        if ext == "m3u8" { return .m3u8 }
        if ext == "mpd" { return .mpd }
        if ext == "webm" { return .webm }
        if ext == "mp4" { return .mp4 }
        return .unknown
    }

    private func originString(from url: URL?) -> String? {
        guard let url, let scheme = url.scheme, let host = url.host else { return nil }
        if let port = url.port {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    private func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
