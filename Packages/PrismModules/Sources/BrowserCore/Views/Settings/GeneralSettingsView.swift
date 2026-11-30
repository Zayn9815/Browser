import PrismCore
import SwiftUI

internal struct GeneralSettingsView: View {
    @Bindable var store: BrowserStore
    @State private var homepageDraft: String = ""
    @State private var didLoadHomepage = false

    var body: some View {
        List {
            Section("Search & Navigation") {
                Picker("Default Search Engine", selection: Binding(
                    get: { store.selectedSearchEngine },
                    set: { store.selectSearchEngine($0) }
                )) {
                    ForEach(SearchEngineOption.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .prismGlassListRow()

                HStack {
                    Text("Homepage")
                    Spacer()
                    TextField("Start Page", text: $homepageDraft)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.done)
                        .foregroundStyle(.secondary)
                        .onChange(of: homepageDraft) { _, newValue in
                            guard didLoadHomepage else { return }
                            store.setHomepageURLString(newValue)
                        }
                        .onSubmit {
                            commitHomepage(showConfirmationToast: true)
                        }
                }
                .prismGlassListRow()
            }

            Section("Display & Browsing") {
                Stepper(
                    value: Binding(
                        get: { store.settings.defaultPageZoom },
                        set: { store.setDefaultPageZoom($0) }
                    ),
                    in: 0.75...1.50,
                    step: 0.05
                ) {
                    HStack {
                        Text("Default Page Zoom")
                        Spacer()
                        Text("\(Int((store.settings.defaultPageZoom * 100).rounded()))%")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .prismGlassListRow()

                Toggle(
                    "Request Desktop Site by Default",
                    isOn: Binding(
                        get: { store.settings.defaultRequestDesktopSite },
                        set: { store.setDefaultRequestDesktopSite($0) }
                    )
                )
                .prismGlassListRow()

                Toggle(
                    "Smart Dark Mode for Websites",
                    isOn: Binding(
                        get: { store.globalDarkModeEnabled },
                        set: { _ in store.toggleGlobalDarkMode() }
                    )
                )
                .prismGlassListRow()

                Toggle(
                    "Auto-Hide Address Bar on Scroll",
                    isOn: Binding(
                        get: { store.settings.autoHideToolbarOnScroll },
                        set: { store.setAutoHideToolbarOnScroll($0) }
                    )
                )
                .prismGlassListRow()

                Toggle(
                    "Open External App Links (tel / mailto)",
                    isOn: Binding(
                        get: { store.settings.openExternalAppLinks },
                        set: { store.setOpenExternalAppLinks($0) }
                    )
                )
                .prismGlassListRow()
            }
        }
        .prismSettingsListStyle()
        .navigationTitle("General & Browsing")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            homepageDraft = store.settings.homepageURLString
            didLoadHomepage = true
        }
        .onDisappear {
            commitHomepage(showConfirmationToast: false)
        }
    }

    private func commitHomepage(showConfirmationToast: Bool) {
        let trimmed = homepageDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        store.setHomepageURLString(trimmed)
        if showConfirmationToast {
            store.showToast(trimmed.isEmpty ? "Homepage reset to Start Page" : "Homepage saved")
        }
    }
}
