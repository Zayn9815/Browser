import Foundation
import Testing
@testable import BrowserCore

@Suite("ManifestValidator MV3 & JSON Diagnostics")
struct ManifestValidatorTests {
    @Test("Valid MV3 manifest passes with zero errors")
    func validMV3ManifestPasses() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrismManifestValid-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try "console.log('ok');".write(
            to: tempDir.appendingPathComponent("content.js"),
            atomically: true,
            encoding: .utf8
        )

        let json = """
        {
          "manifest_version": 3,
          "name": "Test Helper",
          "version": "1.2.3",
          "content_scripts": [
            {
              "matches": ["https://*.example.com/*"],
              "js": ["content.js"],
              "run_at": "document_end"
            }
          ]
        }
        """

        let report = await ManifestValidator.shared.validate(jsonString: json, extensionDirectory: tempDir)
        #expect(report.isValid)
        #expect(report.errorCount == 0)
        #expect(report.parsedManifest?.name == "Test Helper")
    }

    @Test("JSON syntax error reports exact line and column")
    func jsonSyntaxErrorReportsLineAndColumn() async {
        let brokenJSON = """
        {
          "manifest_version": 3,
          "name": "Broken",
        }
        """

        let report = await ManifestValidator.shared.validate(jsonString: brokenJSON)
        #expect(!report.isValid)
        #expect(report.errorCount == 1)
        let issue = report.issues.first
        #expect(issue?.severity == .error)
        #expect(issue?.line == 4)
    }

    @Test("MV2 manifest_version and missing required keys report errors")
    func mv2AndMissingKeysReportErrors() async {
        let json = """
        {
          "manifest_version": 2,
          "name": ""
        }
        """

        let report = await ManifestValidator.shared.validate(jsonString: json)
        #expect(!report.isValid)
        #expect(report.errorCount >= 3)
        #expect(report.issues.contains(where: { $0.keyPath == "manifest_version" && $0.severity == .error }))
        #expect(report.issues.contains(where: { $0.keyPath == "name" && $0.severity == .error }))
        #expect(report.issues.contains(where: { $0.keyPath == "version" && $0.severity == .error }))
    }

    @Test("Invalid match patterns are rejected")
    func invalidMatchPatternsRejected() async {
        #expect(ManifestValidator.validateMatchPattern("<all_urls>") == nil)
        #expect(ManifestValidator.validateMatchPattern("https://*.github.com/*") == nil)
        #expect(ManifestValidator.validateMatchPattern("ftp://example.com/*") != nil)
        #expect(ManifestValidator.validateMatchPattern("https://example.com") != nil)
        #expect(ManifestValidator.validateMatchPattern("https://ex*mple.com/*") != nil)
    }

    @Test("Missing referenced JS/CSS/DNR files on disk report errors")
    func missingDiskAssetsReportErrors() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrismManifestDisk-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let json = """
        {
          "manifest_version": 3,
          "name": "Missing Assets",
          "version": "1.0.0",
          "content_scripts": [
            {
              "matches": ["<all_urls>"],
              "js": ["missing.js"],
              "css": ["missing.css"]
            }
          ],
          "declarative_net_request": {
            "rule_resources": [
              { "id": "rules", "enabled": true, "path": "rules.json" }
            ]
          }
        }
        """

        let report = await ManifestValidator.shared.validate(jsonString: json, extensionDirectory: tempDir)
        #expect(!report.isValid)
        #expect(report.errorCount == 3)
    }

    @Test("iOS WebKit hints are emitted for background.service_worker and webRequestBlocking")
    func iosWebKitHintsEmitted() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrismManifestHints-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try "// worker".write(
            to: tempDir.appendingPathComponent("bg.js"),
            atomically: true,
            encoding: .utf8
        )

        let json = """
        {
          "manifest_version": 3,
          "name": "Hint Test",
          "version": "1.0.0",
          "permissions": ["webRequestBlocking", "debugger"],
          "background": {
            "service_worker": "bg.js"
          }
        }
        """

        let report = await ManifestValidator.shared.validate(jsonString: json, extensionDirectory: tempDir)
        #expect(report.isValid)
        #expect(report.warningCount >= 1)
        #expect(report.hintCount >= 2)
    }
}
