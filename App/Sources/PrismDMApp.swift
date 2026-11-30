import BrowserCore
import ParallelDownloader
import PrismCore
import SwiftData
import SwiftUI
import VaultManager

@main
public struct PrismDMApp: App {
    @UIApplicationDelegateAdaptor(PrismAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    @State private var browserStore = BrowserStore()
    @State private var downloadStore = ParallelDownloadStore()
    @State private var themeEngine = PrismThemeEngine.shared
    private let audioCenter = BackgroundAudioCenter.shared
    @State private var modelContainer: ModelContainer?
    @State private var storageInitError: String?

    public init() {
        // Install offline crash capture before SwiftData initialization so startup failures are captured
        PrismCrashManager.shared.install()

        var resolvedContainer: ModelContainer?
        var resolvedError: String?

        do {
            resolvedContainer = try VaultSchemaRegistry.makeModelContainer()
        } catch {
            PrismLogCenter.record(
                .fault,
                category: .app,
                "Initial PrismDM Vault ModelContainer failed: \(error.localizedDescription). Quarantining corrupt store and retrying."
            )
            _ = VaultSchemaRegistry.quarantineCorruptStore()
            do {
                resolvedContainer = try VaultSchemaRegistry.makeModelContainer()
            } catch let retryError {
                PrismLogCenter.record(
                    .fault,
                    category: .app,
                    "Vault ModelContainer recovery failed after quarantine: \(retryError.localizedDescription)"
                )
                resolvedError = retryError.localizedDescription
            }
        }

        _modelContainer = State(initialValue: resolvedContainer)
        _storageInitError = State(initialValue: resolvedError)
    }

    public var body: some Scene {
        let tokens = themeEngine.tokens
        WindowGroup {
            Group {
                if let modelContainer {
                    RootShellCoordinatorView(
                        browserStore: browserStore,
                        downloadStore: downloadStore,
                        audioCenter: audioCenter
                    )
                    .modelContainer(modelContainer)
                } else {
                    StorageRecoveryFallbackView(
                        errorMessage: storageInitError ?? "Unable to initialize local Vault database.",
                        onRetryRecovery: {
                            retryStorageRecovery()
                        }
                    )
                }
            }
            .environment(themeEngine)
            .tint(tokens.accent)
            .preferredColorScheme(tokens.preferredColorScheme)
            .onAppear {
                PrivacyCurtainWindowController.shared.isEnabled = browserStore.settings.privacyCurtainEnabled
            }
            .onChange(of: browserStore.settings.privacyCurtainEnabled) { _, newValue in
                PrivacyCurtainWindowController.shared.isEnabled = newValue
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .background {
                    browserStore.handleSceneBackgrounded(isBackgroundAudioActive: audioCenter.isPlaying)
                    browserStore.authService.lock()
                    browserStore.revokeIncognitoExtensionGrants()
                } else if newPhase == .active {
                    if browserStore.settings.developerModeEnabled {
                        Task { @MainActor in
                            await browserStore.syncUnpackedExtensionsIfNeeded()
                        }
                    }
                }
            }
        }
    }

    private func retryStorageRecovery() {
        _ = VaultSchemaRegistry.quarantineCorruptStore()
        do {
            modelContainer = try VaultSchemaRegistry.makeModelContainer()
            storageInitError = nil
        } catch {
            storageInitError = error.localizedDescription
        }
    }
}

private struct StorageRecoveryFallbackView: View {
    let errorMessage: String
    let onRetryRecovery: () -> Void
    @Environment(PrismThemeEngine.self) private var themeEngine

    var body: some View {
        let tokens = themeEngine.tokens
        ZStack {
            PrismThemeBackdropView()
            VStack(spacing: 18) {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(tokens.accent)

                Text("Vault Storage Recovery")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(tokens.primaryText)

                Text("PrismDM could not open its local database after quarantining the previous store. Your media files in Documents/Vault and PrivateVault remain untouched.")
                    .font(.subheadline)
                    .foregroundStyle(tokens.secondaryText)
                    .multilineTextAlignment(.center)

                Text(errorMessage)
                    .font(.caption.monospaced())
                    .foregroundStyle(tokens.destructive)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)

                Button {
                    onRetryRecovery()
                } label: {
                    Label("Quarantine & Retry Database", systemImage: "arrow.clockwise")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(tokens.accent)
            }
            .padding(24)
            .prismGlassCard(cornerRadius: 24, prominent: true)
            .padding(.horizontal, 24)
        }
        .ignoresSafeArea()
    }
}
