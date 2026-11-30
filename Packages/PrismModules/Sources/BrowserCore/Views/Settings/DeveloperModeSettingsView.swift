import ExtensionEngine
import PrismCore
import SwiftUI

internal struct DeveloperModeSettingsView: View {
    @Bindable var store: BrowserStore
    @State private var isSyncing = false

    var body: some View {
        List {
            Section("Developer Mode") {
                Toggle(
                    "Enable Developer Mode",
                    isOn: Binding(
                        get: { store.settings.developerModeEnabled },
                        set: { newValue in
                            store.settings.developerModeEnabled = newValue
                            store.settings.save()
                        }
                    )
                )
                .prismGlassListRow()

                Toggle(
                    "Preserve DevTools Logs on Navigate",
                    isOn: Binding(
                        get: { store.settings.devToolsPreserveLogsOnNavigate },
                        set: { newValue in
                            store.settings.devToolsPreserveLogsOnNavigate = newValue
                            store.settings.save()
                        }
                    )
                )
                .prismGlassListRow()
            }

            Section("Extensions") {
                Button {
                    store.presentSheet(.extensionsManager)
                } label: {
                    HStack {
                        Label("Manage Extensions", systemImage: "puzzlepiece.extension.fill")
                        Spacer()
                        Text("\(store.extensionCoordinator.installedExtensions.count)")
                            .foregroundStyle(.secondary)
                    }
                }
                .prismGlassListRow()

                if store.settings.developerModeEnabled {
                    Button {
                        guard !isSyncing else { return }
                        isSyncing = true
                        Task { @MainActor in
                            await store.syncUnpackedExtensionsIfNeeded()
                            isSyncing = false
                            store.showToast("Synced unpacked extensions.")
                        }
                    } label: {
                        HStack {
                            Label("Sync Unpacked Extensions", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            if isSyncing {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isSyncing)
                    .prismGlassListRow()

                    Button {
                        store.presentSheet(.devToolsDrawer)
                    } label: {
                        Label("Open DevTools Drawer", systemImage: "wrench.and.screwdriver.fill")
                    }
                    .prismGlassListRow()
                }
            }
        }
        .prismSettingsListStyle()
        .navigationTitle("Developer Mode & Extensions")
    }
}
