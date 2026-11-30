import AdBlockEngine
import PrismCore
import SwiftUI
import VaultManager

internal struct PrivacySecuritySettingsView: View {
    @Bindable var store: BrowserStore

    var body: some View {
        List {
            Section("Vault & App Privacy") {
                Toggle(
                    "Privacy Screen in App Switcher",
                    isOn: Binding(
                        get: { store.settings.privacyCurtainEnabled },
                        set: { store.setPrivacyCurtainEnabled($0) }
                    )
                )
                .prismGlassListRow()

                NavigationLink {
                    VaultPINSetupView(authService: store.authService)
                } label: {
                    HStack {
                        Label("Private Vault PIN", systemImage: "key.fill")
                        Spacer()
                        Text(store.authService.hasConfiguredPIN ? "Configured" : "Not Set")
                            .foregroundStyle(.secondary)
                    }
                }
                .prismGlassListRow()

                Button("Lock Private Vault & Incognito Now", role: .destructive) {
                    store.authService.lock()
                    store.showToast("Private Vault & Incognito locked.")
                }
                .prismGlassListRow()
            }

            Section("Browsing Data") {
                NavigationLink {
                    ClearBrowsingDataView(store: store)
                } label: {
                    Label("Clear Browsing Data…", systemImage: "trash")
                        .foregroundStyle(.red)
                }
                .prismGlassListRow()
            }

            Section("Session Diagnostics") {
                LabeledContent("Active WebView Pool", value: "\(store.webViewPool.liveTabCount) / \(store.webViewPool.maxLiveWebViews)")
                    .prismGlassListRow()
                LabeledContent("Trackers Blocked This Session", value: "\(store.trackerMonitor.sessionTotalBlocked)")
                    .prismGlassListRow()
                LabeledContent("Pop-ups Blocked This Session", value: "\(store.blockedPopupsCount)")
                    .prismGlassListRow()
                LabeledContent("Offline Filter Shards", value: AdBlockManifestLoader.summary())
                    .prismGlassListRow()
            }
        }
        .prismSettingsListStyle()
        .navigationTitle("Privacy, Security & Data")
        .navigationBarTitleDisplayMode(.inline)
    }
}
