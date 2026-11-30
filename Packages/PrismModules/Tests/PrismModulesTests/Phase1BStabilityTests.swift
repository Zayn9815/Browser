import Foundation
import SDMCore
import Testing
import WebKit
@testable import MediaInterceptor
@testable import ParallelDownloader
@testable import PrismPlayer

@Suite("Phase 1B Stability & Security Verification")
struct Phase1BStabilityTests {
    // MARK: - BrowserSessionHeaderAdapter

    @Test("Rejects credentials in Referer, strips fragment, and enforces printable ASCII across all three builders")
    func browserHeaderSanitizationUnified() {
        let adapter = BrowserSessionHeaderAdapter()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let targetURL = URL(string: "https://cdn.example.com/hls/video.m3u8")!

        // 1. Credentials in Referer must be rejected across SDM, FFmpeg CRLF, and HTTP Dictionary
        let credSession = BrowserSessionContext(
            cookies: [],
            userAgent: "PrismDM/2.0",
            pageReferer: URL(string: "https://user:secret@example.com/watch/1#frag")!,
            origin: "https://example.com"
        )
        let sdmCred = adapter.makeSDMRequestContext(from: credSession, for: targetURL, now: now)
        let crlfCred = adapter.makeFFmpegCRLFHeaders(from: credSession, for: targetURL, now: now)
        let dictCred = adapter.makeHTTPHeadersDictionary(from: credSession, for: targetURL, now: now)
        #expect(sdmCred?.referrer == nil)
        #expect(!crlfCred.contains("Referer:"))
        #expect(dictCred["Referer"] == nil)

        // 2. Fragment must be stripped consistently across all three builders
        let fragSession = BrowserSessionContext(
            cookies: [],
            userAgent: "PrismDM/2.0",
            pageReferer: URL(string: "https://example.com/watch/42?t=10#chapter2")!,
            origin: "https://example.com"
        )
        let sdmFrag = adapter.makeSDMRequestContext(from: fragSession, for: targetURL, now: now)
        let crlfFrag = adapter.makeFFmpegCRLFHeaders(from: fragSession, for: targetURL, now: now)
        let dictFrag = adapter.makeHTTPHeadersDictionary(from: fragSession, for: targetURL, now: now)
        #expect(sdmFrag?.referrer?.absoluteString == "https://example.com/watch/42?t=10")
        #expect(crlfFrag.contains("Referer: https://example.com/watch/42?t=10\r\n"))
        #expect(dictFrag["Referer"] == "https://example.com/watch/42?t=10")

        // 3. Non-ASCII scalars (> 0x7E) and control chars (< 0x20) must be rejected
        let nonASCIISession = BrowserSessionContext(
            cookies: [
                BrowserCookieSnapshot(
                    name: "tok",
                    value: "caf\u{00E9}",
                    domain: ".example.com",
                    path: "/",
                    isSecure: true,
                    isHostOnly: false,
                    expiresAtUnix: now.timeIntervalSince1970 + 600
                ),
            ],
            userAgent: "PrismDM/2.0 \u{1F680}",
            pageReferer: URL(string: "https://example.com/ok")!,
            origin: "https://ex\u{00E9}mple.com"
        )
        let dictNonASCII = adapter.makeHTTPHeadersDictionary(from: nonASCIISession, for: targetURL, now: now)
        #expect(dictNonASCII["User-Agent"] == nil)
        #expect(dictNonASCII["Origin"] == nil)
        #expect(dictNonASCII["Cookie"] == nil)
        #expect(dictNonASCII["Referer"] == "https://example.com/ok")
    }

    // MARK: - YTDLPExtractorService Ephemeral Cookies & Sweep

    @Test("Hardens Netscape cookie export against expired, non-finite, and injected control chars and sweeps stale files")
    func ytdlpEphemeralCookieHardeningAndSweep() throws {
        YTDLPExtractorService.sweepStaleEphemeralCookies()
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let session = BrowserSessionContext(
            cookies: [
                // Valid session cookie (nil expiry)
                BrowserCookieSnapshot(
                    name: "sid",
                    value: "valid123",
                    domain: ".example.com",
                    path: "/",
                    isSecure: true,
                    isHostOnly: false,
                    expiresAtUnix: nil
                ),
                // Expired cookie -> must be filtered
                BrowserCookieSnapshot(
                    name: "expired",
                    value: "old",
                    domain: ".example.com",
                    path: "/",
                    isSecure: true,
                    isHostOnly: false,
                    expiresAtUnix: now.timeIntervalSince1970 - 10
                ),
                // Non-finite expiry -> must be filtered
                BrowserCookieSnapshot(
                    name: "nan_exp",
                    value: "bad",
                    domain: ".example.com",
                    path: "/",
                    isSecure: true,
                    isHostOnly: false,
                    expiresAtUnix: .nan
                ),
                // Tab/newline/NUL injection -> must be filtered
                BrowserCookieSnapshot(
                    name: "inject\tname",
                    value: "abc",
                    domain: ".example.com",
                    path: "/",
                    isSecure: true,
                    isHostOnly: false,
                    expiresAtUnix: now.timeIntervalSince1970 + 300
                ),
                BrowserCookieSnapshot(
                    name: "inject_val",
                    value: "abc\r\ndef",
                    domain: ".example.com",
                    path: "/",
                    isSecure: true,
                    isHostOnly: false,
                    expiresAtUnix: now.timeIntervalSince1970 + 300
                ),
                BrowserCookieSnapshot(
                    name: "nul_val",
                    value: "abc\0def",
                    domain: ".example.com",
                    path: "/",
                    isSecure: true,
                    isHostOnly: false,
                    expiresAtUnix: now.timeIntervalSince1970 + 300
                ),
            ]
        )

        let fileURL = YTDLPExtractorService.writeEphemeralNetscapeCookies(from: session, now: now)
        #expect(fileURL != nil)

        if let fileURL {
            let content = try String(contentsOf: fileURL, encoding: .utf8)
            #expect(content.contains("sid\tvalid123"))
            #expect(!content.contains("expired"))
            #expect(!content.contains("nan_exp"))
            #expect(!content.contains("inject"))
            #expect(!content.contains("nul_val"))

            YTDLPExtractorService.sweepStaleEphemeralCookies()
            #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        }
    }

    // MARK: - HLSPlaylistParser EXT-X-MAP BYTERANGE

    @Test("Parses EXT-X-MAP BYTERANGE into HLSParsedInitMap with exact HTTP Range header")
    func hlsInitMapByteRangeParsing() {
        let baseURL = URL(string: "https://cdn.example.com/video/playlist.m3u8")!
        let m3u8 = """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-TARGETDURATION:6
        #EXT-X-MAP:URI="stream.mp4",BYTERANGE="720@0"
        #EXTINF:6.000,
        #EXT-X-BYTERANGE:100000@720
        stream.mp4
        #EXTINF:6.000,
        #EXT-X-BYTERANGE:120000
        stream.mp4
        #EXT-X-ENDLIST
        """

        let parsed = HLSPlaylistParser.parseMediaPlaylist(from: m3u8, baseURL: baseURL)
        #expect(parsed.initMaps.count == 1)
        #expect(parsed.initMaps[0] == HLSParsedInitMap(
            url: URL(string: "https://cdn.example.com/video/stream.mp4")!,
            byteRangeHeader: "bytes=0-719"
        ))
        #expect(parsed.initMapURL?.absoluteString == "https://cdn.example.com/video/stream.mp4")
        #expect(parsed.segments.count == 2)
        #expect(parsed.segments[0].byteRangeHeader == "bytes=720-100719")
        #expect(parsed.segments[1].byteRangeHeader == "bytes=100720-220719")
        #expect(!parsed.hasUnsupportedDRM)
    }

    // MARK: - MediaInterceptorCoordinator Epoch & Re-attach

    @MainActor
    @Test("Increments tabEpoch on clearTab and safely re-attaches script message handler")
    func mediaInterceptorEpochAndReattach() {
        let coordinator = MediaInterceptorCoordinator()
        let tabID = UUID()

        #expect(coordinator.currentEpoch(for: tabID) == 0)
        coordinator.clearTab(tabID)
        #expect(coordinator.currentEpoch(for: tabID) == 1)
        coordinator.clearTab(tabID)
        #expect(coordinator.currentEpoch(for: tabID) == 2)

        let controller = WKUserContentController()
        coordinator.attach(to: controller, tabID: tabID)
        // Re-attaching must remove prior handler first instead of throwing NSInvalidArgumentException
        coordinator.attach(to: controller, tabID: tabID)
        #expect(!coordinator.isFrameOriginDRMBlocked("https://example.com", for: tabID))
    }

    @Test("Bundled MediaSniffer.user.js uses WeakRef and avoids EME probe false positives")
    func mediaSnifferScriptInvariants() {
        let script = MediaInterceptorCoordinator.makeMediaSnifferUserScript()
        #expect(script != nil)
        let source = script?.source ?? ""
        #expect(source.contains("new WeakRef(video)"))
        #expect(!source.contains("requestMediaKeySystemAccess"))
    }

    // MARK: - NativeAVPlayerEngine Teardown & Generation Guard

    @MainActor
    @Test("NativeAVPlayerEngine teardown advances loadGeneration and is safely idempotent")
    func nativeAVPlayerTeardownIdempotent() {
        let engine = NativeAVPlayerEngine()
        let initialGen = engine.currentLoadGeneration
        engine.teardown()
        #expect(engine.currentLoadGeneration == initialGen + 1)
        #expect(!engine.isPlaying)
        // Second teardown must be a clean no-op without observer double-removal crashes
        engine.teardown()
        #expect(engine.currentLoadGeneration == initialGen + 2)
    }
}
