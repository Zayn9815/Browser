import PrismCore
import SwiftUI

/// Installs a remote `.user.js` from GitHub, Gist, GreasyFork, or any HTTPS raw script URL.
public struct RemoteExtensionInstallSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PrismThemeEngine.self) private var themeEngine

    @State private var urlString: String = ""
    @State private var isInstalling: Bool = false
    @State private var errorMessage: String?

    private let installer: RemoteExtensionInstaller
    private let onInstalled: (UnpackedExtensionRecord) -> Void

    public init(
        installer: RemoteExtensionInstaller = .shared,
        onInstalled: @escaping (UnpackedExtensionRecord) -> Void
    ) {
        self.installer = installer
        self.onInstalled = onInstalled
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        NavigationStack {
            Form {
                Section("Userscript URL (GitHub / Gist / GreasyFork)") {
                    TextField("https://gist.github.com/...", text: $urlString)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    Text("GitHub blob URLs and Gist links are automatically converted to raw `.user.js` endpoints and wrapped in a Manifest V3 package.")
                        .font(.caption)
                        .foregroundStyle(tokens.secondaryText)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(tokens.destructive)
                    }
                }
            }
            .navigationTitle("Install Remote Userscript")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await install() }
                    } label: {
                        if isInstalling {
                            ProgressView()
                        } else {
                            Text("Install")
                        }
                    }
                    .disabled(isInstalling || urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .prismThemedScrollChrome()
        }
    }

    private func install() async {
        isInstalling = true
        errorMessage = nil
        defer { isInstalling = false }
        do {
            let record = try await installer.installFromRemoteURL(urlString)
            onInstalled(record)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Presents the 4 starter MV3 extension templates so developers can scaffold and edit on-device.
public struct ExtensionTemplatesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PrismThemeEngine.self) private var themeEngine

    @State private var customName: String = ""
    @State private var isCreating: Bool = false
    @State private var errorMessage: String?

    private let installer: RemoteExtensionInstaller
    private let onCreated: (UnpackedExtensionRecord) -> Void

    public init(
        installer: RemoteExtensionInstaller = .shared,
        onCreated: @escaping (UnpackedExtensionRecord) -> Void
    ) {
        self.installer = installer
        self.onCreated = onCreated
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        NavigationStack {
            List {
                Section("Optional Name") {
                    TextField("Custom extension name (optional)", text: $customName)
                        .autocorrectionDisabled()
                }

                Section("Starter MV3 Templates") {
                    ForEach(ExtensionTemplateKind.allCases) { template in
                        Button {
                            Task { await create(template) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: template.systemImage)
                                    .font(.title3)
                                    .foregroundStyle(tokens.accent)
                                    .frame(width: 32)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(template.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(tokens.primaryText)
                                    Text(template.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(tokens.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(tokens.accent)
                            }
                            .padding(.vertical, 4)
                        }
                        .disabled(isCreating)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(tokens.destructive)
                    }
                }
            }
            .navigationTitle("New Extension from Template")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .prismThemedScrollChrome()
        }
    }

    private func create(_ template: ExtensionTemplateKind) async {
        isCreating = true
        errorMessage = nil
        defer { isCreating = false }
        do {
            let record = try await installer.createFromTemplate(template, customName: customName)
            onCreated(record)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
