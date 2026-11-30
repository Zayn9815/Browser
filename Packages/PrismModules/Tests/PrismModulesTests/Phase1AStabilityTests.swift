import Foundation
import Testing
@testable import AdBlockEngine
@testable import BrowserCore
@testable import VaultManager

@Suite("Phase 1A Stability & Concurrency Verification")
struct Phase1AStabilityTests {
    @Test("SitePreferenceRecord.darkModeEnabled defaults to nil and supports explicit false override")
    func sitePreferenceTriStateDarkMode() {
        let defaultRecord = SitePreferenceRecord(host: "Example.COM")
        #expect(defaultRecord.host == "example.com")
        #expect(defaultRecord.darkModeEnabled == nil)

        let globalDarkMode = true
        #expect((defaultRecord.darkModeEnabled ?? globalDarkMode) == true)

        let explicitLightRecord = SitePreferenceRecord(host: "light.example.com", darkModeEnabled: false)
        #expect(explicitLightRecord.darkModeEnabled == false)
        #expect((explicitLightRecord.darkModeEnabled ?? globalDarkMode) == false)

        let explicitDarkRecord = SitePreferenceRecord(host: "dark.example.com", darkModeEnabled: true)
        #expect(explicitDarkRecord.darkModeEnabled == true)
        #expect((explicitDarkRecord.darkModeEnabled ?? false) == true)
    }

    @Test("BrowserSettingsSnapshot decodes partial and empty JSON with resilient defaults and clamping")
    func browserSettingsResilientDecoding() throws {
        let emptyData = Data("{}".utf8)
        let decodedEmpty = try JSONDecoder().decode(BrowserSettingsSnapshot.self, from: emptyData)
        #expect(decodedEmpty == BrowserSettingsSnapshot())

        let partialJSON = """
        {
          "blockAdsEasyList": false,
          "defaultPageZoom": 4.2,
          "maxLiveWebViews": 99,
          "homepageURLString": "https://example.com"
        }
        """
        let decodedHigh = try JSONDecoder().decode(BrowserSettingsSnapshot.self, from: Data(partialJSON.utf8))
        #expect(decodedHigh.blockAdsEasyList == false)
        #expect(decodedHigh.blockTrackersEasyPrivacy == true)
        #expect(decodedHigh.defaultPageZoom == 1.50)
        #expect(decodedHigh.maxLiveWebViews == 8)
        #expect(decodedHigh.homepageURLString == "https://example.com")

        let lowJSON = """
        {
          "defaultPageZoom": 0.1,
          "maxLiveWebViews": 0
        }
        """
        let decodedLow = try JSONDecoder().decode(BrowserSettingsSnapshot.self, from: Data(lowJSON.utf8))
        #expect(decodedLow.defaultPageZoom == 0.75)
        #expect(decodedLow.maxLiveWebViews == 2)
    }

    @Test("AdBlockCompilerError exposes descriptive messages for new failure cases")
    func adBlockErrorDescriptions() {
        let unavailable = AdBlockCompilerError.ruleListStoreUnavailable
        let failed = AdBlockCompilerError.compilationFailed(identifier: "easylist_shard_0")
        #expect(unavailable.errorDescription?.isEmpty == false)
        #expect(failed.errorDescription?.contains("easylist_shard_0") == true)
    }

    @Test("YouTubeAdShield.user.js sanitizes fetch headers, throttles observers, and cleans up on disable")
    func youtubeAdShieldHardeningChecks() throws {
        let script = try #require(AdBlockRuleCompiler.loadYouTubeAdShieldScript())
        #expect(script.contains("new Headers(response.headers)"))
        #expect(script.contains("headers.delete('content-length')"))
        #expect(script.contains("headers.delete('content-encoding')"))
        #expect(script.contains("application/json; charset=utf-8"))
        #expect(script.contains("requestAnimationFrame"))
        #expect(script.contains("attributeFilter: ['class']"))
        #expect(script.contains("subtree: false"))
        #expect(script.contains("removeCosmeticCSS"))
        #expect(script.contains("restoreSavedMuteIfNeeded"))
    }

    @Test("BrowserDialogRequest.cancel() invokes safe default callbacks")
    @MainActor
    func dialogRequestCancelDefaults() {
        var alertDismissed = false
        let alert = BrowserDialogRequest.jsAlert(id: UUID(), host: "example.com", message: "Hi") {
            alertDismissed = true
        }
        alert.cancel()
        #expect(alertDismissed == true)

        var confirmResult: Bool?
        let confirm = BrowserDialogRequest.jsConfirm(id: UUID(), host: "example.com", message: "Proceed?") { decision in
            confirmResult = decision
        }
        confirm.cancel()
        #expect(confirmResult == false)

        var promptResult: String? = "initial"
        let prompt = BrowserDialogRequest.jsPrompt(id: UUID(), host: "example.com", prompt: "Name?", defaultText: "A") { value in
            promptResult = value
        }
        prompt.cancel()
        #expect(promptResult == nil)

        var authUser: String? = "u"
        var authPass: String? = "p"
        let auth = BrowserDialogRequest.httpAuth(id: UUID(), host: "example.com", realm: "Protected") { u, p in
            authUser = u
            authPass = p
        }
        auth.cancel()
        #expect(authUser == nil)
        #expect(authPass == nil)
    }

    @Test("SingleShotContinuationBox resumes once on explicit resume, cancel, or deinit")
    @MainActor
    func singleShotContinuationBoxSafety() async {
        // Explicit resume ignores subsequent calls
        let firstValue: String = await withCheckedContinuation { continuation in
            let box = SingleShotContinuationBox(continuation: continuation, defaultValue: "default")
            box.resume(with: "first")
            box.resume(with: "second")
            box.cancel()
        }
        #expect(firstValue == "first")

        // Cancel resumes with default value
        let canceledValue: Bool = await withCheckedContinuation { continuation in
            let box = SingleShotContinuationBox(continuation: continuation, defaultValue: false)
            box.cancel()
            box.resume(with: true)
        }
        #expect(canceledValue == false)

        // Deinit without explicit resume safely resumes with default value
        let deinitValue: Int = await withCheckedContinuation { continuation in
            _ = SingleShotContinuationBox(continuation: continuation, defaultValue: 42)
        }
        #expect(deinitValue == 42)
    }
}
