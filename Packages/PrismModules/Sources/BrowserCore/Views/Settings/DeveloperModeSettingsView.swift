import ExtensionEngine
import PrismCore
import SwiftUI

public struct DeveloperModeSettingsView: View {
    @Bindable private var store: BrowserStore

    public init(store: BrowserStore) {
        self.store = store
    }

    public var body: some View {
        List {
            Section {
                Toggle(
                    "Developer Mode",
                    isOn: Binding(
                        get: { store.settings.developerModeEnabled },
                        set: { store.setDeveloperModeEnabled($0) }
                    )
                )
                .prismGlassListRow()

                Toggle(
                    "Safari Web Inspector (isInspectable)",
                    isOn: Binding(
                        get: { store.settings.webInspectorEnabled },
                        set: { store.setWebInspectorEnabled($0) }
                    )
                )
                .prismGlassListRow()

                Toggle(
                    "Auto-Sync Unpacked Extensions",
                    isOn: Binding(
                        get: { store.settings.autoWatchUnpackedExtensions },
                        set: { store.setAutoWatchUnpackedExtensions($0) }
                    )
                )
                .prismGlassListRow()

                Toggle(
                    "Preserve DevTools Logs on Navigate",
                    isOn: Binding(
                        get: { store.settings.devToolsPreserveLogsOnNavigate },
                        set: { store.setDevToolsPreserveLogsOnNavigate($0) }
                    )
                )
                .prismGlassListRow()
            } header: {
                Text("Developer Controls")
            } footer: {
                Text("Enable Developer Mode to inspect live tabs, edit unpacked extensions, and hot-reload scripts.")
            }

            Section("Tools") {
                Button {
                    store.presentSheet(.extensionsManager)
                } label: {
                    HStack {
                        Label("Manage Extensions", systemImage: "puzzlepiece.extension.fill")
                        Spacer()
                        Text("\(store.extensionCoordinator.extensions.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .prismGlassListRow()

                Button {
                    store.presentSheet(.devToolsDrawer)
                } label: {
                    Label("Open Web DevTools Drawer", systemImage: "wrench.and.screwdriver.fill")
                }
                .prismGlassListRow()
            }
        }
        .prismSettingsListStyle()
        .navigationTitle("Developer & Extensions")
        .navigationBarTitleDisplayMode(.inline)
    }
}
