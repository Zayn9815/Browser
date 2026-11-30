import PrismCore
import SwiftUI

public struct ExtensionInstallReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable private var coordinator: ExtensionRuntimeCoordinator
    @State private var themeEngine = PrismThemeEngine.shared

    @State private var isInstalling = false
    @State private var installError: String?
    @State private var hostAccessMode: HostAccessMode = .onSpecificSites
    @State private var allowInIncognito = false

    private let packageURL: URL
    private let onInstalled: @MainActor (InstalledExtension) -> Void

    public init(
        coordinator: ExtensionRuntimeCoordinator,
        packageURL: URL,
        onInstalled: @escaping @MainActor (InstalledExtension) -> Void
    ) {
        self.coordinator = coordinator
        self.packageURL = packageURL
        self.onInstalled = onInstalled
    }

    private var packageFileName: String {
        packageURL.lastPathComponent.isEmpty ? packageURL.absoluteString : packageURL.lastPathComponent
    }

    private var packageKindLabel: String {
        if packageURL.hasDirectoryPath || (try? packageURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            return "Unpacked Extension Folder"
        }
        let lower = packageURL.lastPathComponent.lowercased()
        if lower.hasSuffix(".zip") { return "ZIP Archive (.zip)" }
        if lower.hasSuffix(".user.js") { return "Userscript (.user.js)" }
        if lower.hasSuffix(".user.css") { return "User Style (.user.css)" }
        if lower.hasSuffix(".crx") { return "Chrome Extension (.crx)" }
        if lower.hasSuffix(".prismext") { return "PrismDM Extension (.prismext)" }
        return packageURL.isFileURL ? "Extension Package" : "Remote Extension URL"
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        NavigationStack {
            List {
                Section("Package Review") {
                    HStack(spacing: 12) {
                        Image(systemName: "puzzlepiece.extension.fill")
                            .font(.title2)
                            .foregroundStyle(tokens.accent)
                            .frame(width: 44, height: 44)
                            .prismGlassCard(cornerRadius: 12)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(packageFileName)
                                .font(.headline)
                                .foregroundStyle(tokens.primaryText)
                                .lineLimit(2)
                            Text(packageKindLabel)
                                .font(.caption)
                                .foregroundStyle(tokens.secondaryText)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Source")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(tokens.secondaryText)
                        Text(packageURL.absoluteString)
                            .font(.caption.monospaced())
                            .foregroundStyle(tokens.primaryText)
                            .lineLimit(3)
                    }
                }
                .prismGlassListRow()

                Section("Security & Sandbox Defaults") {
                    Label(
                        "Protected auth pages (Google/Apple Sign-In) and internal schemes are always blocked.",
                        systemImage: "lock.shield.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(tokens.secondaryText)

                    Picker("Initial Site Access", selection: $hostAccessMode) {
                        ForEach(HostAccessMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    Toggle("Allow in Private / Incognito Tabs", isOn: $allowInIncognito)
                }
                .prismGlassListRow()

                if let installError {
                    Section {
                        Label(installError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(tokens.destructive)
                    }
                    .prismGlassListRow()
                }

                Section {
                    Button {
                        performInstall()
                    } label: {
                        HStack {
                            Spacer()
                            if isInstalling {
                                ProgressView()
                                    .padding(.trailing, 6)
                            }
                            Text(isInstalling ? "Installing…" : "Install Extension")
                                .font(.headline)
                            Spacer()
                        }
                    }
                    .disabled(isInstalling)
                }
                .prismGlassListRow()
            }
            .listStyle(.insetGrouped)
            .prismThemedScrollChrome()
            .navigationTitle("Review Extension")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .prismThemedSheetChrome()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func performInstall() {
        isInstalling = true
        installError = nil
        Task { @MainActor in
            let didStartAccess = packageURL.startAccessingSecurityScopedResource()
            defer {
                if didStartAccess {
                    packageURL.stopAccessingSecurityScopedResource()
                }
            }
            do {
                let installed = try await coordinator.install(from: packageURL)
                coordinator.setHostAccessMode(hostAccessMode, for: installed.id)
                coordinator.setAllowInIncognito(allowInIncognito, for: installed.id)
                isInstalling = false
                onInstalled(installed)
                dismiss()
            } catch {
                isInstalling = false
                installError = error.localizedDescription
            }
        }
    }
}
