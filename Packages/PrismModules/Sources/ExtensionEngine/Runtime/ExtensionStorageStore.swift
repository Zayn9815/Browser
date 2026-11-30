import Foundation

public actor ExtensionStorageStore {
    public static let maxLocalBytes = 10 * 1024 * 1024 // 10 MB

    private let baseStorageDirectory: URL
    private var memoryCache: [String: [ExtensionStorageArea: [String: JSONValue]]] = [:]

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseStorageDirectory = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.baseStorageDirectory = appSupport.appendingPathComponent("PrismExtensionsStorage", isDirectory: true)
        }
    }

    public func get(
        extensionID: String,
        area: ExtensionStorageArea,
        keys: [String]? = nil,
        defaults: [String: JSONValue]? = nil
    ) throws -> [String: JSONValue] {
        let store = try loadArea(extensionID: extensionID, area: area)
        if let keys {
            var result: [String: JSONValue] = [:]
            for key in keys {
                if let val = store[key] {
                    result[key] = val
                } else if let defVal = defaults?[key] {
                    result[key] = defVal
                }
            }
            return result
        }
        if let defaults {
            var merged = defaults
            for (k, v) in store {
                merged[k] = v
            }
            return merged
        }
        return store
    }

    public func set(
        extensionID: String,
        area: ExtensionStorageArea,
        items: [String: JSONValue]
    ) throws -> [String: StorageChange] {
        var store = try loadArea(extensionID: extensionID, area: area)
        var changes: [String: StorageChange] = [:]

        for (key, newVal) in items {
            let oldVal = store[key]
            if oldVal != newVal {
                changes[key] = StorageChange(oldValue: oldVal, newValue: newVal)
            }
            store[key] = newVal
        }

        try saveArea(store, extensionID: extensionID, area: area)
        return changes
    }

    public func remove(
        extensionID: String,
        area: ExtensionStorageArea,
        keys: [String]
    ) throws -> [String: StorageChange] {
        var store = try loadArea(extensionID: extensionID, area: area)
        var changes: [String: StorageChange] = [:]

        for key in keys {
            if let oldVal = store.removeValue(forKey: key) {
                changes[key] = StorageChange(oldValue: oldVal, newValue: nil)
            }
        }

        try saveArea(store, extensionID: extensionID, area: area)
        return changes
    }

    public func clear(
        extensionID: String,
        area: ExtensionStorageArea
    ) throws -> [String: StorageChange] {
        let store = try loadArea(extensionID: extensionID, area: area)
        var changes: [String: StorageChange] = [:]
        for (key, oldVal) in store {
            changes[key] = StorageChange(oldValue: oldVal, newValue: nil)
        }
        try saveArea([:], extensionID: extensionID, area: area)
        return changes
    }

    public func getBytesInUse(
        extensionID: String,
        area: ExtensionStorageArea,
        keys: [String]? = nil
    ) throws -> Int {
        let subset = try get(extensionID: extensionID, area: area, keys: keys)
        let data = try JSONEncoder().encode(subset)
        return data.count
    }

    public func deleteAllStorage(forExtensionID extensionID: String) throws {
        memoryCache.removeValue(forKey: extensionID)
        let dir = baseStorageDirectory.appendingPathComponent(extensionID, isDirectory: true)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }

    private func fileURL(extensionID: String, area: ExtensionStorageArea) -> URL {
        baseStorageDirectory
            .appendingPathComponent(extensionID, isDirectory: true)
            .appendingPathComponent("\(area.rawValue).json")
    }

    private func loadArea(extensionID: String, area: ExtensionStorageArea) throws -> [String: JSONValue] {
        if let cached = memoryCache[extensionID]?[area] {
            return cached
        }
        if area == .session {
            return [:]
        }
        let url = fileURL(extensionID: extensionID, area: area)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return [:]
        }
        let data = try Data(contentsOf: url)
        let decoded = try JSONDecoder().decode([String: JSONValue].self, from: data)
        var extCache = memoryCache[extensionID] ?? [:]
        extCache[area] = decoded
        memoryCache[extensionID] = extCache
        return decoded
    }

    private func saveArea(_ store: [String: JSONValue], extensionID: String, area: ExtensionStorageArea) throws {
        var extCache = memoryCache[extensionID] ?? [:]
        extCache[area] = store
        memoryCache[extensionID] = extCache

        if area == .session {
            return
        }

        let data = try JSONEncoder().encode(store)
        if data.count > Self.maxLocalBytes {
            throw ExtensionEngineError.storageQuotaExceeded
        }

        let url = fileURL(extensionID: extensionID, area: area)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
