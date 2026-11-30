import Foundation
import Observation
import WebKit

public enum AdBlockCompilerError: LocalizedError, Sendable {
    case manifestMissing
    case shardMissing(String)
    case shardRuleCeilingExceeded(identifier: String, count: Int)
    case invalidAllowlistJSON
    case ruleListStoreUnavailable
    case compilationFailed(identifier: String)

    public var errorDescription: String? {
        switch self {
        case .manifestMissing:
            return "Offline AdBlockShards/manifest.json was not found in the app bundle."
        case .shardMissing(let filename):
            return "AdBlock shard file is missing: \(filename)"
        case .shardRuleCeilingExceeded(let identifier, let count):
            return "AdBlock shard \(identifier) has \(count) rules, exceeding WebKit's 150,000 rule ceiling."
        case .invalidAllowlistJSON:
            return "Unable to encode per-site allowlist JSON."
        case .ruleListStoreUnavailable:
            return "WebKit content rule list store is unavailable."
        case .compilationFailed(let identifier):
            return "Failed to compile AdBlock rule list shard: \(identifier)"
        }
    }
}

@Observable
@MainActor
public final class AdBlockRuleCompiler: AdBlockRuleProviding {
    public static let shared = AdBlockRuleCompiler()
    public static let webKitRuleLimit = 150_000
    public static let recommendedShardCeiling = 125_000

    public private(set) var isReady = false
    public private(set) var compiledRuleLists: [WKContentRuleList] = []
    public private(set) var loadedManifest: AdBlockManifest?
    public private(set) var totalActiveRules: Int = 0
    public private(set) var lastErrorMessage: String?

    private let bundle: Bundle
    private var compiledBaseShards: [(sourceList: String, list: WKContentRuleList)] = []
    private var preparationTask: Task<[(sourceList: String, list: WKContentRuleList)], Error>?
    private var didCleanupOrphanedAllowlists = false

    private var controllerApplyGenerations: [ObjectIdentifier: Int] = [:]
    private var attachedListsByController: [ObjectIdentifier: [WKContentRuleList]] = [:]

    public init(bundle: Bundle = .main) {
        self.bundle = bundle
    }

    public func prepareRuleLists(allowlistedHosts: Set<String> = []) async throws -> [WKContentRuleList] {
        try await prepareRuleLists(
            allowlistedHosts: allowlistedHosts,
            enabledSourceLists: ["easylist", "easyprivacy"]
        )
    }

    public func prepareRuleLists(
        allowlistedHosts: Set<String> = [],
        enabledSourceLists: Set<String>
    ) async throws -> [WKContentRuleList] {
        _ = allowlistedHosts
        let baseEntries: [(sourceList: String, list: WKContentRuleList)]
        if !compiledBaseShards.isEmpty {
            baseEntries = compiledBaseShards
        } else if let inFlight = preparationTask {
            baseEntries = try await inFlight.value
        } else {
            let task = Task { @MainActor [weak self] () throws -> [(sourceList: String, list: WKContentRuleList)] in
                guard let self else { return [] }
                return try await self.compileOrLookupBaseShards()
            }
            preparationTask = task
            do {
                baseEntries = try await task.value
                compiledBaseShards = baseEntries
                preparationTask = nil
            } catch {
                preparationTask = nil
                lastErrorMessage = error.localizedDescription
                throw error
            }
        }

        let normalizedSources = Set(enabledSourceLists.map { $0.lowercased() })
        let filtered = baseEntries
            .filter { normalizedSources.contains($0.sourceList.lowercased()) }
            .map(\.list)

        compiledRuleLists = filtered
        isReady = true
        return filtered
    }

    public func apply(
        to userContentController: WKUserContentController,
        siteHost: String?,
        allowlistedHosts: Set<String>
    ) async {
        await apply(
            to: userContentController,
            siteHost: siteHost,
            allowlistedHosts: allowlistedHosts,
            enabledSourceLists: ["easylist", "easyprivacy"]
        )
    }

    public func apply(
        to userContentController: WKUserContentController,
        siteHost: String?,
        allowlistedHosts: Set<String>,
        enabledSourceLists: Set<String>
    ) async {
        let controllerKey = ObjectIdentifier(userContentController)
        let generation = (controllerApplyGenerations[controllerKey] ?? 0) + 1
        controllerApplyGenerations[controllerKey] = generation

        // Remove only AdBlock's previously attached rule lists so Extension DNR lists survive
        if let previouslyAttached = attachedListsByController.removeValue(forKey: controllerKey) {
            for list in previouslyAttached {
                userContentController.remove(list)
            }
        }

        if allowlistedHosts.contains("*")
            || enabledSourceLists.isEmpty
            || Self.isHostAllowlisted(siteHost, in: allowlistedHosts) {
            return
        }

        do {
            let lists = try await prepareRuleLists(
                allowlistedHosts: allowlistedHosts,
                enabledSourceLists: enabledSourceLists
            )
            guard controllerApplyGenerations[controllerKey] == generation else {
                return
            }
            for list in lists {
                userContentController.add(list)
            }
            attachedListsByController[controllerKey] = lists
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func clearGeneration(for userContentController: WKUserContentController) {
        let controllerKey = ObjectIdentifier(userContentController)
        controllerApplyGenerations.removeValue(forKey: controllerKey)
        attachedListsByController.removeValue(forKey: controllerKey)
    }

    /// Subdomain-aware allowlist matching (`example.com` matches `example.com` and `sub.example.com`,
    /// but does not match `notexample.com`).
    public static func isHostAllowlisted(_ siteHost: String?, in allowlistedHosts: Set<String>) -> Bool {
        if allowlistedHosts.contains("*") {
            return true
        }
        guard let host = siteHost?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !host.isEmpty else {
            return false
        }
        for rawEntry in allowlistedHosts {
            let entry = rawEntry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !entry.isEmpty else { continue }
            if host == entry || host.hasSuffix(".\(entry)") {
                return true
            }
        }
        return false
    }

    /// One-time cleanup removing legacy `prism_allowlist_*` rule lists from `WKContentRuleListStore`.
    public func cleanupOrphanedAllowlistRuleLists() async {
        guard !didCleanupOrphanedAllowlists else { return }
        didCleanupOrphanedAllowlists = true
        guard let store = WKContentRuleListStore.default() else { return }

        let identifiers: [String] = await withCheckedContinuation { continuation in
            store.getAvailableContentRuleListIdentifiers { ids in
                continuation.resume(returning: ids ?? [])
            }
        }

        for identifier in identifiers where identifier.hasPrefix("prism_allowlist_") {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.removeContentRuleList(forIdentifier: identifier) { _ in
                    continuation.resume()
                }
            }
        }
    }

    public static func validateManifest(_ manifest: AdBlockManifest) throws {
        for shard in manifest.shards {
            if shard.ruleCount > webKitRuleLimit {
                throw AdBlockCompilerError.shardRuleCeilingExceeded(identifier: shard.identifier, count: shard.ruleCount)
            }
        }
    }

    public static func loadYouTubeAdShieldScript() -> String? {
        guard let url = Bundle.module.url(forResource: "YouTubeAdShield.user", withExtension: "js") else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    // MARK: - Private Compilation & Disk Caching

    private func compileOrLookupBaseShards() async throws -> [(sourceList: String, list: WKContentRuleList)] {
        guard let manifest = AdBlockManifestLoader.loadBundledManifest(in: bundle) else {
            throw AdBlockCompilerError.manifestMissing
        }
        try Self.validateManifest(manifest)
        loadedManifest = manifest

        guard let store = WKContentRuleListStore.default() else {
            throw AdBlockCompilerError.ruleListStoreUnavailable
        }

        await cleanupOrphanedAllowlistRuleLists()

        var results: [(sourceList: String, list: WKContentRuleList)] = []
        var activeRuleCount = 0

        for shard in manifest.shards {
            if let cached = await lookupRuleList(identifier: shard.identifier, in: store) {
                results.append((shard.sourceList, cached))
                activeRuleCount += shard.ruleCount
                continue
            }

            let stem = (shard.filename as NSString).deletingPathExtension
            let ext = (shard.filename as NSString).pathExtension
            guard let fileURL = bundle.url(
                forResource: stem,
                withExtension: ext.isEmpty ? "json" : ext,
                subdirectory: "AdBlockShards"
            ) else {
                throw AdBlockCompilerError.shardMissing(shard.filename)
            }

            let jsonString = try String(contentsOf: fileURL, encoding: .utf8)
            let compiled = try await compileRuleList(identifier: shard.identifier, json: jsonString, in: store)
            results.append((shard.sourceList, compiled))
            activeRuleCount += shard.ruleCount
        }

        totalActiveRules = activeRuleCount
        return results
    }

    private func lookupRuleList(identifier: String, in store: WKContentRuleListStore) async -> WKContentRuleList? {
        await withCheckedContinuation { continuation in
            store.lookUpContentRuleList(forIdentifier: identifier) { list, _ in
                continuation.resume(returning: list)
            }
        }
    }

    private func compileRuleList(
        identifier: String,
        json: String,
        in store: WKContentRuleListStore
    ) async throws -> WKContentRuleList {
        guard let list = try await store.compileContentRuleList(
            forIdentifier: identifier,
            encodedContentRuleList: json
        ) else {
            throw AdBlockCompilerError.compilationFailed(identifier: identifier)
        }
        return list
    }
}
