import Foundation

public enum ManifestParser: Sendable {
    public static func parse(data: Data) throws -> ExtensionManifest {
        let decoder = JSONDecoder()
        let manifest: ExtensionManifest
        do {
            manifest = try decoder.decode(ExtensionManifest.self, from: data)
        } catch {
            throw ExtensionEngineError.invalidManifest(error.localizedDescription)
        }

        guard manifest.manifestVersion == 2 || manifest.manifestVersion == 3 else {
            throw ExtensionEngineError.invalidManifest(
                "Unsupported manifest_version \(manifest.manifestVersion); expected 2 or 3."
            )
        }

        guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ExtensionEngineError.invalidManifest("Manifest 'name' must not be empty.")
        }

        guard !manifest.version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ExtensionEngineError.invalidManifest("Manifest 'version' must not be empty.")
        }

        return manifest
    }

    public static func parse(fileURL: URL) throws -> ExtensionManifest {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw ExtensionEngineError.missingManifest
        }
        let data = try Data(contentsOf: fileURL)
        return try parse(data: data)
    }
}
