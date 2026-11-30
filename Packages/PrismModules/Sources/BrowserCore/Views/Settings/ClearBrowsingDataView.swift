import PrismCore
import SwiftData
import SwiftUI

internal struct ClearBrowsingDataView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Bindable var store: BrowserStore

    @State private var clearHistory = true
    @State private var clearCookies = true
    @State private var clearCaches = true
    @State private var clearTabSnapshots = true
    @State private var clearSitePreferences = false
    @State private var showConfirm = false
    @State private var isClearing = false

    private var hasAnySelection: Bool {
        clearHistory || clearCookies || clearCaches || clearTabSnapshots || clearSitePreferences
    }

    var body: some View {
        List {
            Section {
                Toggle("Browsing History", isOn: $clearHistory)
                    .prismGlassListRow()
                Toggle("Cookies & Signed-In Sessions", isOn: $clearCookies)
                    .prismGlassListRow()
                Toggle("Cached Files, Images & Web Storage", isOn: $clearCaches)
                    .prismGlassListRow()
                Toggle("Saved Tab Previews & Snapshots", isOn: $clearTabSnapshots)
                    .prismGlassListRow()
                Toggle("Site Preferences & AdBlock Allowlist", isOn: $clearSitePreferences)
                    .prismGlassListRow()
            } footer: {
                if clearCookies && store.googleAccount.isSignedIn {
                    Text("Clearing cookies will also sign you out of Google and other websites. Bookmarks and Vault downloads are always preserved.")
                } else {
                    Text("Bookmarks and downloaded Vault files are never deleted.")
                }
            }

            Section {
                Button(role: .destructive) {
                    showConfirm = true
                } label: {
                    HStack {
                        Spacer()
                        if isClearing {
                            ProgressView()
                        } else {
                            Text("Clear Selected Data")
                                .fontWeight(.semibold)
                        }
                        Spacer()
                    }
                }
                .disabled(!hasAnySelection || isClearing)
                .prismGlassListRow()
            }
        }
        .prismSettingsListStyle()
        .navigationTitle("Clear Browsing Data")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Clear selected browsing data?",
            isPresented: $showConfirm,
            titleVisibility: .visible
        ) {
            Button("Clear Now", role: .destructive) {
                Task { await performClear() }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func performClear() async {
        isClearing = true
        defer { isClearing = false }

        await store.clearBrowsingData(
            BrowsingDataClearOptions(
                clearHistory: clearHistory,
                clearCookies: clearCookies,
                clearCaches: clearCaches,
                clearTabSnapshots: clearTabSnapshots,
                clearSitePreferences: clearSitePreferences
            ),
            modelContext: modelContext
        )

        store.showToast("Selected browsing data cleared.")
        dismiss()
    }
}
