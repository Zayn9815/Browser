import CryptoKit
import Foundation
import Testing
import ZIPFoundation
@testable import ExtensionEngine

@Suite("ExtensionEngine Core & Security Tests")
struct ExtensionEngineRuntimeTests {
    // MARK: - CRX Unpacker

    @Test("CRX2 unpacker strips header, verifies PK\\x03\\x04, and derives deterministic 32-char [a-p] ID")
    func crx2Unpacker() throws {
        let publicKey = Data("test-rsa-public-key-der".utf8)
        let signature = Data("test-signature".utf8)
        let fakeZIP = Data([0x50, 0x4B, 0x03, 0x04, 0x14, 0x00, 0x00, 0x00])

        var crx = Data([0x43, 0x72, 0x32, 0x34]) // Cr24
        appendUInt32LE(&crx, 2)
        appendUInt32LE(&crx, UInt32(publicKey.count))
        appendUInt32LE(&crx, UInt32(signature.count))
        crx.append(publicKey)
        crx.append(signature)
        crx.append(fakeZIP)

        let result = try CRXUnpacker.unpack(data: crx)
        #expect(result.version == 2)
        #expect(result.zipData == fakeZIP)
        #expect(result.publicKeyDER == publicKey)
        #expect(result.extensionID.count == 32)
        #expect(result.extensionID.allSatisfy { ("a"..."p").contains($0) })
        #expect(result.extensionID == CRXUnpacker.deriveExtensionID(fromPublicKeyDER: publicKey))
    }

    @Test("CRX3 unpacker parses CrxFileHeader protobuf crx_id and strips header")
    func crx3Unpacker() throws {
        // SignedData { crx_id (field 1, 16 bytes) = 0x00..0x0f }
        let crxIDBytes = Data(0..<16)
        var signedDataProto = Data([0x0A, UInt8(crxIDBytes.count)])
        signedDataProto.append(crxIDBytes)

        // CrxFileHeader { signed_header_data (field 10000, wireType 2 -> tag (10000 << 3) | 2 = 80002) }
        var headerProto = Data()
        appendVarint(&headerProto, (10_000 << 3) | 2)
        appendVarint(&headerProto, UInt64(signedDataProto.count))
        headerProto.append(signedDataProto)

        let fakeZIP = Data([0x50, 0x4B, 0x03, 0x04, 0x0A, 0x00])
        var crx = Data([0x43, 0x72, 0x32, 0x34]) // Cr24
        appendUInt32LE(&crx, 3)
        appendUInt32LE(&crx, UInt32(headerProto.count))
        crx.append(headerProto)
        crx.append(fakeZIP)

        let result = try CRXUnpacker.unpack(data: crx)
        #expect(result.version == 3)
        #expect(result.zipData == fakeZIP)
        #expect(result.extensionID == "aaabacadaeafagahaiajakalamanaoap")
    }

    @Test("CRX unpacker rejects invalid magic, unsupported version, and missing ZIP payload")
    func crxUnpackerErrors() {
        #expect(throws: ExtensionEngineError.invalidCRXMagic) {
            try CRXUnpacker.unpack(data: Data("NOTCRX123456".utf8))
        }

        var badVersion = Data([0x43, 0x72, 0x32, 0x34])
        appendUInt32LE(&badVersion, 99)
        appendUInt32LE(&badVersion, 0)
        #expect(throws: ExtensionEngineError.unsupportedCRXVersion(99)) {
            try CRXUnpacker.unpack(data: badVersion)
        }

        var missingZIP = Data([0x43, 0x72, 0x32, 0x34])
        appendUInt32LE(&missingZIP, 3)
        appendUInt32LE(&missingZIP, 0)
        missingZIP.append(Data("NOZIP".utf8))
        #expect(throws: ExtensionEngineError.missingZIPPayload) {
            try CRXUnpacker.unpack(data: missingZIP)
        }
    }

    // MARK: - URL Match Pattern Compiler

    @Test("URLMatchPatternCompiler handles <all_urls>, subdomains, globs, and excludes")
    func urlMatchPatterns() throws {
        let example = try #require(URL(string: "https://sub.example.com/app/index.html"))
        let other = try #require(URL(string: "https://other.org/home"))

        #expect(URLMatchPatternCompiler.matches(url: example, matchPatterns: ["<all_urls>"]))
        #expect(URLMatchPatternCompiler.matches(url: example, matchPatterns: ["https://*.example.com/app/*"]))
        #expect(!URLMatchPatternCompiler.matches(url: other, matchPatterns: ["https://*.example.com/app/*"]))
        #expect(!URLMatchPatternCompiler.matches(
            url: example,
            matchPatterns: ["*://*.example.com/*"],
            excludeMatches: ["https://sub.example.com/app/*"]
        ))
        #expect(URLMatchPatternCompiler.matches(
            url: example,
            matchPatterns: [],
            includeGlobs: ["/https:\\/\\/.*\\.example\\.com\\/app\\/.*/"]
        ))
    }

    // MARK: - Zip-Slip, Symlink, & Bomb Guards

    @Test("ExtensionPackageInstaller blocks Zip-Slip traversal paths")
    func zipSlipGuard() throws {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrismZipSlip-\(UUID().uuidString)", isDirectory: true)
        let prefix = baseURL.standardizedFileURL.path + "/"

        #expect(throws: ExtensionEngineError.unsafeArchivePath("../evil.js")) {
            try ExtensionPackageInstaller.validateEntryPath(
                "../evil.js",
                againstBaseURL: baseURL,
                basePrefix: prefix,
                isDirectory: false
            )
        }
        #expect(throws: ExtensionEngineError.unsafeArchivePath("/etc/passwd")) {
            try ExtensionPackageInstaller.validateEntryPath(
                "/etc/passwd",
                againstBaseURL: baseURL,
                basePrefix: prefix,
                isDirectory: false
            )
        }
        #expect(throws: ExtensionEngineError.unsafeArchivePath("a\\b\\c.js")) {
            try ExtensionPackageInstaller.validateEntryPath(
                "a\\b\\c.js",
                againstBaseURL: baseURL,
                basePrefix: prefix,
                isDirectory: false
            )
        }

        let valid = try ExtensionPackageInstaller.validateEntryPath(
            "scripts/content.js",
            againstBaseURL: baseURL,
            basePrefix: prefix,
            isDirectory: false
        )
        #expect(valid.path.hasPrefix(prefix))
    }

    @Test("ExtensionPackageInstaller rejects symlinks and enforces 2,000-entry archive cap")
    func archiveSymlinkAndEntryLimit() throws {
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrismArchiveLimits-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        // 1. Symlink entry rejection
        let symlinkZip = workDir.appendingPathComponent("symlink.zip")
        let archive1 = try Archive(url: symlinkZip, accessMode: .create)
        try archive1.addEntry(
            with: "link.txt",
            type: .symlink,
            uncompressedSize: Int64(9),
            provider: { _, _ in Data("/etc/hosts".utf8) }
        )

        let dest1 = workDir.appendingPathComponent("out1", isDirectory: true)
        #expect(throws: ExtensionEngineError.symlinkNotAllowed("link.txt")) {
            try ExtensionPackageInstaller.extractArchiveSafely(from: symlinkZip, to: dest1)
        }

        // 2. 2,000-entry cap
        let manyZip = workDir.appendingPathComponent("many.zip")
        let archive2 = try Archive(url: manyZip, accessMode: .create)
        let smallData = Data("x".utf8)
        for idx in 0...ExtensionPackageInstaller.maxEntryCount {
            try archive2.addEntry(
                with: "f_\(idx).txt",
                type: .file,
                uncompressedSize: Int64(smallData.count),
                compressionMethod: .none,
                provider: { _, _ in smallData }
            )
        }

        let dest2 = workDir.appendingPathComponent("out2", isDirectory: true)
        #expect(throws: ExtensionEngineError.archiveEntryLimitExceeded(ExtensionPackageInstaller.maxEntryCount)) {
            try ExtensionPackageInstaller.extractArchiveSafely(from: manyZip, to: dest2)
        }
    }

    @Test("ExtensionPackageInstaller verifies UserScript SRI SHA-256")
    func sriVerification() throws {
        let payload = Data("console.log('prism');".utf8)
        let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()

        try ExtensionPackageInstaller.verifySRI(data: payload, expectedSHA256Hex: digest, url: "https://cdn.example.com/lib.js")
        #expect(throws: ExtensionEngineError.sriVerificationFailed(url: "https://cdn.example.com/lib.js")) {
            try ExtensionPackageInstaller.verifySRI(
                data: payload,
                expectedSHA256Hex: "0000000000000000000000000000000000000000000000000000000000000000",
                url: "https://cdn.example.com/lib.js"
            )
        }
    }

    // MARK: - DNR Compiler

    @Test("ExtensionDNRCompiler converts MV3 rules to ASCII-validated WebKit ContentRuleList JSON")
    func dnrCompilation() throws {
        let dnrJSON = """
        [
          {
            "id": 1,
            "priority": 10,
            "action": { "type": "block" },
            "condition": {
              "urlFilter": "||ads.example.com^",
              "resourceTypes": ["script", "image"],
              "domainType": "thirdParty"
            }
          },
          {
            "id": 2,
            "priority": 5,
            "action": { "type": "upgradeScheme" },
            "condition": {
              "requestDomains": ["secure.example.org"]
            }
          },
          {
            "id": 3,
            "priority": 1,
            "action": { "type": "block" },
            "condition": {
              "urlFilter": "https://non-ascii-éxample.com/"
            }
          }
        ]
        """

        let compiled = try ExtensionDNRCompiler.compileJSONRules(from: Data(dnrJSON.utf8))
        #expect(compiled.ruleCount == 2)
        #expect(compiled.jsonString.utf8.allSatisfy { $0 < 0x80 })
        #expect(compiled.jsonString.contains("make-https"))
        #expect(compiled.jsonString.contains("third-party"))
        #expect(!compiled.jsonString.contains("éxample"))
    }

    // MARK: - Helpers

    private func appendUInt32LE(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }

    private func appendVarint(_ data: inout Data, _ value: UInt64) {
        var v = value
        while v >= 0x80 {
            data.append(UInt8((v & 0x7F) | 0x80))
            v >>= 7
        }
        data.append(UInt8(v))
    }
}
