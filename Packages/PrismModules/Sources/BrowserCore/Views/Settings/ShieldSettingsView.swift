import PrismCore
import SwiftUI

internal struct ShieldSettingsView: View {
    @Bindable var store: BrowserStore

    var body: some View {
        List {
            Section {
                Toggle(
                    "Ad & Tracker Blocker",
                    isOn: Binding(
                        get: { store.globalAdBlockEnabled },
                        set: { store.setGlobalAdBlockEnabled($0) }
                    )
                )
                .prismGlassListRow()

                if store.globalAdBlockEnabled {
                    Toggle(
                        "Block Ads (EasyList)",
                        isOn: Binding(
                            get: { store.settings.blockAdsEasyList },
                            set: { store.setEasyListEnabled($0) }
                        )
                    )
                    .prismGlassListRow()

                    Toggle(
                        "Block Trackers (EasyPrivacy)",
                        isOn: Binding(
                            get: { store.settings.blockTrackersEasyPrivacy },
                            set: { store.setEasyPrivacyEnabled($0) }
                        )
                    )
                    .prismGlassListRow()
                }

                Toggle(
                    "Block Pop-ups & Redirects",
                    isOn: Binding(
                        get: { store.settings.blockPopups },
                        set: { store.setBlockPopups($0) }
                    )
                )
                .prismGlassListRow()

                Toggle(
                    "HTTPS-Only Mode",
                    isOn: Binding(
                        get: { store.settings.httpsOnlyEnabled },
                        set: { store.setHTTPSOnlyEnabled($0) }
                    )
                )
                .prismGlassListRow()

                Toggle(
                    "Strip Tracking Parameters (UTM / fbclid)",
                    isOn: Binding(
                        get: { store.settings.stripTrackingParameters },
                        set: { store.setStripTrackingParameters($0) }
                    )
                )
                .prismGlassListRow()

                Toggle(
                    "Block JavaScript (Strict)",
                    isOn: Binding(
                        get: { store.settings.blockJavaScript },
                        set: { store.setBlockJavaScript($0) }
                    )
                )
                .prismGlassListRow()

                NavigationLink {
                    AllowlistedSitesView(store: store)
                } label: {
                    HStack {
                        Text("Allowlisted Sites")
                        Spacer()
                        Text("\(store.allowlistedHosts.count)")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .prismGlassListRow()
            } footer: {
                Text("Offline WebKit Content Blocker lists run natively with zero remote filter requests. HTTPS-Only automatically falls back to HTTP if a site does not support TLS.")
            }
        }
        .prismSettingsListStyle()
        .navigationTitle("Shield & Protection")
        .navigationBarTitleDisplayMode(.inline)
    }
}

internal struct AllowlistedSitesView: View {
    @Bindable var store: BrowserStore
    @State private var newHostInput = ""

    private var sortedHosts: [String] {
        store.allowlistedHosts.sorted()
    }

    var body: some View {
        List {
            Section("Add Trusted Domain") {
                HStack {
                    TextField("example.com", text: $newHostInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.done)
                        .onSubmit(addHost)
                    Button("Add", action: addHost)
                        .disabled(newHostInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .prismGlassListRow()
            }

            Section("Sites With AdBlock Paused") {
                if sortedHosts.isEmpty {
                    ContentUnavailableView(
                        "No Allowlisted Sites",
                        systemImage: "shield.checkered",
                        description: Text("Ads and trackers are blocked on all websites.")
                    )
                    .prismGlassListRow()
                } else {
                    ForEach(sortedHosts, id: \.self) { host in
                        Text(host)
                            .prismGlassListRow()
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            store.removeAllowlistedHost(sortedHosts[idx])
                        }
                    }
                }
            }
        }
        .prismSettingsListStyle()
        .navigationTitle("Allowlisted Sites")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func addHost() {
        let trimmed = newHostInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addAllowlistedHost(trimmed)
        newHostInput = ""
    }
}
