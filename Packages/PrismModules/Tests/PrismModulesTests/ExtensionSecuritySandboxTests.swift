import Foundation
import Testing
@testable import ExtensionEngine

@Suite("Extension Security Sandbox")
struct ExtensionSecuritySandboxTests {
    @Test("ExtensionInjectionGate blocks internal schemes, auth hosts, GoogleSignInSheet, and unpermitted Incognito")
    func injectionGateFailClosed() {
        let blockedURLs = [
            "about:blank",
            "prism-ext://ext-1/popup.html",
            "prismdm://install-extension?url=https://example.com/a.user.js",
            "file:///var/mobile/test.html",
            "data:text/html,<h1>hi</h1>",
            "blob:https://example.com/1234",
            "javascript:alert(1)",
            "https://accounts.google.com/o/oauth2/auth",
            "https://myaccount.google.com/security",
            "https://appleid.apple.com/auth/authorize",
            "https://idmsa.apple.com/appleauth/auth",
        ]

        for raw in blockedURLs {
            let url = URL(string: raw)
            let decision = ExtensionInjectionGate.evaluate(
                url: url,
                isIncognito: false,
                allowInIncognito: true,
                isGoogleSignInSheet: false
            )
            #expect(!decision.isAllowed, "Expected \(raw) to be blocked")
        }

        let normalURL = URL(string: "https://example.com/article")!
        #expect(
            ExtensionInjectionGate.evaluate(
                url: normalURL,
                isIncognito: false,
                allowInIncognito: false,
                isGoogleSignInSheet: true
            ) == .blocked(.googleSignInSheet)
        )

        #expect(
            ExtensionInjectionGate.evaluate(
                url: normalURL,
                isIncognito: true,
                allowInIncognito: false,
                isGoogleSignInSheet: false
            ) == .blocked(.incognitoNotAllowed)
        )

        #expect(
            ExtensionInjectionGate.isAllowed(
                url: normalURL,
                isIncognito: true,
                allowInIncognito: true,
                isGoogleSignInSheet: false
            )
        )
    }

    @Test("HostPermissionEvaluator enforces Per-Site Deny -> Per-Site Allow -> HostAccessMode precedence")
    func hostPermissionPrecedence() {
        let targetURL = URL(string: "https://sub.example.com/watch?v=1")!

        // Per-site deny overrides .onAllSites and activeTabGrant
        let denied = HostPermissionEvaluator.evaluate(
            url: targetURL,
            hostAccessMode: .onAllSites,
            matchPatterns: ["<all_urls>"],
            perSiteDecisions: ["example.com": .deny],
            activeTabGranted: true
        )
        #expect(denied == .denied(.perSiteDeny))

        // Per-site allow overrides .onClick and pattern mismatch
        let allowedBySite = HostPermissionEvaluator.evaluate(
            url: targetURL,
            hostAccessMode: .onClick,
            matchPatterns: ["https://other.org/*"],
            perSiteDecisions: ["sub.example.com": .allow],
            activeTabGranted: false
        )
        #expect(allowedBySite == .allowed)

        // .onClick requires activeTabGranted
        #expect(
            HostPermissionEvaluator.evaluate(
                url: targetURL,
                hostAccessMode: .onClick,
                matchPatterns: ["<all_urls>"],
                activeTabGranted: false
            ) == .needsClickGrant
        )
        #expect(
            HostPermissionEvaluator.evaluate(
                url: targetURL,
                hostAccessMode: .onClick,
                matchPatterns: ["<all_urls>"],
                activeTabGranted: true
            ) == .allowed
        )

        // .onSpecificSites matches wildcard subdomain pattern
        #expect(
            HostPermissionEvaluator.evaluate(
                url: targetURL,
                hostAccessMode: .onSpecificSites,
                matchPatterns: ["https://*.example.com/*"]
            ) == .allowed
        )
    }

    @Test("ActiveTabGrantStore scopes ephemeral grants to (extensionID, tabID, origin)")
    @MainActor
    func activeTabGrantScoping() {
        let store = ActiveTabGrantStore()
        let tabA = UUID()
        let tabB = UUID()
        let origin1 = URL(string: "https://example.com/page1")!
        let origin1Same = URL(string: "https://example.com/page2")!
        let origin2 = URL(string: "https://other.org/page1")!

        store.grant(extensionID: "ext-1", tabID: tabA, url: origin1)

        #expect(store.hasGrant(extensionID: "ext-1", tabID: tabA, url: origin1Same))
        #expect(!store.hasGrant(extensionID: "ext-1", tabID: tabA, url: origin2))
        #expect(!store.hasGrant(extensionID: "ext-1", tabID: tabB, url: origin1))
        #expect(!store.hasGrant(extensionID: "ext-2", tabID: tabA, url: origin1))

        store.revokeAll(forTabID: tabA)
        #expect(!store.hasGrant(extensionID: "ext-1", tabID: tabA, url: origin1))
    }

    @Test("GMConnectPolicy enforces default-deny cross-origin, inet_pton loopback/LAN hard-blocks, and cookie suppression")
    func gmConnectPolicyAndInetPton() {
        let pageURL = URL(string: "https://app.example.com/dashboard")!

        // Same-origin is allowed
        #expect(
            GMConnectPolicy.evaluate(
                targetURL: URL(string: "https://app.example.com/api/data")!,
                pageURL: pageURL,
                connectDomains: []
            ).isAllowed
        )

        // Cross-origin is default-denied without @connect
        #expect(
            GMConnectPolicy.evaluate(
                targetURL: URL(string: "https://api.partner.org/v1")!,
                pageURL: pageURL,
                connectDomains: []
            ) == .blocked(.connectDomainDenied)
        )

        // Cross-origin allowed when @connect matches
        #expect(
            GMConnectPolicy.evaluate(
                targetURL: URL(string: "https://api.partner.org/v1")!,
                pageURL: pageURL,
                connectDomains: ["partner.org"]
            ).isAllowed
        )

        // Loopback & private LAN hard-blocked even with @connect *
        let privateTargets = [
            "http://127.0.0.1:8080/secret",
            "http://[::1]:8080/secret",
            "http://localhost:3000/",
            "http://10.0.0.5/admin",
            "http://192.168.1.1/router",
            "http://172.16.5.4/internal",
            "http://169.254.169.254/latest/meta-data/",
            "http://[::ffff:127.0.0.1]:8080/",
        ]
        for raw in privateTargets {
            let decision = GMConnectPolicy.evaluate(
                targetURL: URL(string: raw)!,
                pageURL: pageURL,
                connectDomains: ["*"],
                isDeveloperMode: false
            )
            #expect(!decision.isAllowed, "Expected private/loopback \(raw) to be blocked")
        }

        // Dev Mode + explicit @connect localhost unlocks loopback only (still blocks RFC 1918 LAN)
        #expect(
            GMConnectPolicy.evaluate(
                targetURL: URL(string: "http://localhost:3000/test")!,
                pageURL: pageURL,
                connectDomains: ["localhost"],
                isDeveloperMode: true
            ).isAllowed
        )
        #expect(
            GMConnectPolicy.evaluate(
                targetURL: URL(string: "http://192.168.1.10/test")!,
                pageURL: pageURL,
                connectDomains: ["localhost", "*"],
                isDeveloperMode: true
            ) == .blocked(.privateNetworkBlocked)
        )

        // Sanitized request disables cookie handling
        let req = GMConnectPolicy.makeSanitizedURLRequest(for: URL(string: "https://api.partner.org/v1")!)
        #expect(req.httpShouldHandleCookies == false)
    }
}
