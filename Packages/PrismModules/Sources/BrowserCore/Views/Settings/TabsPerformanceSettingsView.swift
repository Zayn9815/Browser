import PrismCore
import SwiftUI

internal struct TabsPerformanceSettingsView: View {
    @Bindable var store: BrowserStore

    var body: some View {
        List {
            Section {
                Stepper(
                    "Active WebView Pool Limit: \(store.settings.maxLiveWebViews)",
                    value: Binding(
                        get: { store.settings.maxLiveWebViews },
                        set: { store.setMaxLiveWebViews($0) }
                    ),
                    in: 2...8
                )
                .prismGlassListRow()

                Toggle(
                    "Restore Tabs on Launch",
                    isOn: Binding(
                        get: { store.settings.restoreTabsOnStartup },
                        set: { store.setRestoreTabsOnStartup($0) }
                    )
                )
                .prismGlassListRow()

                Toggle(
                    "Close Incognito Tabs When Backgrounded",
                    isOn: Binding(
                        get: { store.settings.autoCloseIncognitoOnBackground },
                        set: { store.setAutoCloseIncognitoOnBackground($0) }
                    )
                )
                .prismGlassListRow()
            } footer: {
                Text("Inactive tabs beyond the pool limit are hibernated to disk snapshots to keep iPhone RAM usage low.")
            }
        }
        .prismSettingsListStyle()
        .navigationTitle("Tabs & Performance")
        .navigationBarTitleDisplayMode(.inline)
    }
}
