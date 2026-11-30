import Foundation

public actor ExtensionRegistryStore {
    private let registryFileURL: URL
    private var cachedExtensions: [String: InstalledExtension]?

    public init(baseDirectory: URL? = nil) {
        let base = baseDirectory ?? ExtensionPackageInstaller.defaultExtensionsDirectory()
        self.registryFileURL = base.appendingPathComponent("registry.json")
    }

    public func loadAll() throws -> [InstalledExtension] {
        let map = try loadMap()
        return map.values.sorted { $0.installedAt < $1.installedAt }
    }

    public func `extension`(withID id: String) throws -> InstalledExtension? {
        let map = try loadMap()
        return map[id]
    }

    public func upsert(_ record: InstalledExtension) throws {
        var map = try loadMap()
        var updated = record
        updated.updatedAt = Date()
        map[record.id] = updated
        try persist(map)
    }

    public func setEnabled(_ isEnabled: Bool, id: String) throws -> InstalledExtension {
        var map = try loadMap()
        guard var existing = map[id] else {
            throw ExtensionEngineError.extensionNotFound(id)
        }
        existing.isEnabled = isEnabled
        existing.updatedAt = Date()
        map[id] = existing
        try persist(map)
        return existing
    }

    public func setHostAccessMode(_ mode: HostAccessMode, id: String) throws -> InstalledExtension {
        var map = try loadMap()
        guard var existing = map[id] else {
            throw ExtensionEngineError.extensionNotFound(id)
        }
        existing.hostAccessMode = mode
        existing.updatedAt = Date()
        map[id] = existing
        try persist(map)
        return existing
    }

    public func setAllowInIncognito(_ allow: Bool, id: String) throws -> InstalledExtension {
        var map = try loadMap()
        guard var existing = map[id] else {
            throw ExtensionEngineError.extensionNotFound(id)
        }
        existing.allowInIncognito = allow
        existing.updatedAt = Date()
        map[id] = existing
        try persist(map)
        return existing
    }

    public func updateGrantedPermissions(_ permissions: [String], id: String) throws -> InstalledExtension {
        var map = try loadMap()
        guard var existing = map[id] else {
            throw ExtensionEngineError.extensionNotFound(id)
        }
        existing.grantedPermissions = permissions
        existing.updatedAt = Date()
        map[id] = existing
        try persist(map)
        return existing
    }

    public func remove(id: String) throws {
        var map = try loadMap()
        guard map.removeValue(forKey: id) != nil else {
            throw ExtensionEngineError.extensionNotFound(id)
        }
        try persist(map)
    }

    private func loadMap() throws -> [String: InstalledExtension] {
        if let cachedExtensions {
            return cachedExtensions
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: registryFileURL.path) else {
            cachedExtensions = [:]
            return [:]
        }
        let data = try Data(contentsOf: registryFileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let list = try decoder.decode([InstalledExtension].self, from: data)
        var map: [String: InstalledExtension] = [:]
        for item in list {
            map[item.id] = item
        }
        cachedExtensions = map
        return map
    }

    private func persist(_ map: [String: InstalledExtension]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: registryFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let sorted = map.values.sorted { $0.installedAt < $1.installedAt }
        let data = try encoder.encode(sorted)
        try data.write(to: registryFileURL, options: .atomic)
        cachedExtensions = map
    }
}
