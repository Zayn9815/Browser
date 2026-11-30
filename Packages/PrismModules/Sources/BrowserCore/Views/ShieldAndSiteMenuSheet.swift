import PrismCore
import SwiftData
import SwiftUI
import VaultManager

public struct ShieldAndSiteMenuSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable private var store: BrowserStore
    @State private var themeEngine = PrismThemeEngine.shared

    public init(store: BrowserStore) {
        self.store = store
    }

    private var hasLoadedPage: Bool {
        store.activeTab.currentURL != nil
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        NavigationStack {
            List {
                Section("Connection & Privacy Shield") {
                    if hasLoadedPage {
                        HStack(spacing: 12) {
                            Image(systemName: store.activeTab.hasOnlySecureContent ? "lock.shield.fill" : "exclamationmark.triangle.fill")
                                .font(.title2)
                                .foregroundStyle(store.activeTab.hasOnlySecureContent ? .green : .orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.activeTab.displayHost)
                                    .font(.headline)
                                    .foregroundStyle(tokens.primaryText)
                                Text(store.activeTab.hasOnlySecureContent
                                    ? "TLS Encrypted Connection (HTTPS)"
                                    : "Unencrypted or Mixed Content")
                                    .font(.caption)
                                    .foregroundStyle(tokens.secondaryText)
                            }
                            Spacer()
                        }
                    } else {
                        HStack(spacing: 12) {
                            Image(systemName: store.activeTab.isIncognito ? "lock.shield.fill" : "shield.lefthalf.filled")
                                .font(.title2)
                                .foregroundStyle(store.activeTab.isIncognito ? .purple : tokens.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.activeTab.isIncognito ? "Private Start Page" : "PrismDM Start Page")
                                    .font(.headline)
                                    .foregroundStyle(tokens.primaryText)
                                Text(store.activeTab.isIncognito
                                    ? "Ephemeral session — zero cookies or history saved"
                                    : "Local Start Page — Shield ready for your next site")
                                    .font(.caption)
                                    .foregroundStyle(tokens.secondaryText)
                            }
                            Spacer()
                        }
                    }

                    HStack {
                        Label(
                            hasLoadedPage ? "Trackers & Ads Blocked" : "Session Trackers Blocked",
                            systemImage: "shield.lefthalf.filled"
                        )
                        Spacer()
                        Text("\(hasLoadedPage ? store.activeTab.blockedTrackerCount : store.trackerMonitor.sessionTotalBlocked)")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(tokens.accent)
                    }

                    Toggle(
                        hasLoadedPage ? "Block Ads & Trackers on This Site" : "Global Ad & Tracker Shield",
                        isOn: Binding(
                            get: { hasLoadedPage ? store.isActiveSiteAdBlockEnabled : store.globalAdBlockEnabled },
                            set: { _ in store.toggleActiveSiteAdBlock() }
                        )
                    )
                }
                .prismGlassListRow()

                Section("Site Appearance") {
                    Stepper(
                        value: Binding(
                            get: { store.settings.defaultPageZoom },
                            set: { store.setDefaultPageZoom($0) }
                        ),
                        in: 0.75...1.50,
                        step: 0.05
                    ) {
                        HStack {
                            Label("Page Zoom", systemImage: "textformat.size")
                            Spacer()
                            Text("\(Int((store.settings.defaultPageZoom * 100).rounded()))%")
                                .foregroundStyle(tokens.secondaryText)
                                .monospacedDigit()
                        }
                    }

                    Toggle(
                        "Dark Mode on This Site",
                        isOn: Binding(
                            get: { store.isActiveTabDarkModeEnabled },
                            set: { _ in store.toggleActiveSiteDarkMode() }
                        )
                    )
                    .disabled(!hasLoadedPage)

                    Toggle(
                        "Request Desktop Site",
                        isOn: Binding(
                            get: { store.activeTab.preferDesktopUserAgent },
                            set: { _ in store.toggleActiveTabDesktopUserAgent() }
                        )
                    )
                    .disabled(!hasLoadedPage)
                }
                .prismGlassListRow()

                Section("Extensions on This Site") {
                    Button {
                        store.presentSheet(.extensionsManager)
                    } label: {
                        HStack {
                            Label("Manage Extensions", systemImage: "puzzlepiece.extension.fill")
                            Spacer()
                            Text("\(store.activeExtensionCount) active")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(tokens.secondaryText)
                        }
                    }
                }
                .prismGlassListRow()
            }
            .listStyle(.insetGrouped)
            .prismThemedScrollChrome()
            .navigationTitle("Shield & Site Controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .prismThemedSheetChrome()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

public struct BookmarksAndHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \BookmarkRecord.createdAt, order: .reverse) private var bookmarks: [BookmarkRecord]
    @Query(sort: \HistoryRecord.visitedAt, order: .reverse) private var history: [HistoryRecord]

    @State private var selectedSection = 0
    @State private var searchText = ""
    @State private var showClearHistoryConfirm = false

    private let onSelectURL: @MainActor (URL) -> Void

    public init(onSelectURL: @escaping @MainActor (URL) -> Void) {
        self.onSelectURL = onSelectURL
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Library", selection: $selectedSection) {
                    Text("Bookmarks").tag(0)
                    Text("History").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                List {
                    if selectedSection == 0 {
                        let filtered = searchText.isEmpty
                            ? bookmarks
                            : bookmarks.filter {
                                $0.title.localizedCaseInsensitiveContains(searchText) ||
                                $0.urlString.localizedCaseInsensitiveContains(searchText)
                            }
                        if filtered.isEmpty {
                            if searchText.isEmpty {
                                ContentUnavailableView("No Bookmarks", systemImage: "bookmark")
                                    .listRowBackground(Color.clear)
                            } else {
                                ContentUnavailableView.search(text: searchText)
                                    .listRowBackground(Color.clear)
                            }
                        } else {
                            Section {
                                ForEach(filtered) { item in
                                    Button {
                                        if let url = URL(string: item.urlString) {
                                            onSelectURL(url)
                                            dismiss()
                                        }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title)
                                                .font(.body.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text(item.urlString)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .onDelete { offsets in
                                    for idx in offsets {
                                        modelContext.delete(filtered[idx])
                                    }
                                    try? modelContext.save()
                                }
                            }
                            .prismGlassListRow()
                        }
                    } else {
                        let filtered = searchText.isEmpty
                            ? history
                            : history.filter {
                                $0.title.localizedCaseInsensitiveContains(searchText) ||
                                $0.urlString.localizedCaseInsensitiveContains(searchText)
                            }
                        if filtered.isEmpty {
                            if searchText.isEmpty {
                                ContentUnavailableView("No Browsing History", systemImage: "clock")
                                    .listRowBackground(Color.clear)
                            } else {
                                ContentUnavailableView.search(text: searchText)
                                    .listRowBackground(Color.clear)
                            }
                        } else {
                            Section {
                                ForEach(filtered) { item in
                                    Button {
                                        if let url = URL(string: item.urlString) {
                                            onSelectURL(url)
                                            dismiss()
                                        }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title)
                                                .font(.body.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            HStack {
                                                Text(item.host)
                                                Spacer()
                                                Text(item.visitedAt, style: .relative)
                                            }
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .onDelete { offsets in
                                    for idx in offsets {
                                        modelContext.delete(filtered[idx])
                                    }
                                    try? modelContext.save()
                                }
                            }
                            .prismGlassListRow()
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            .background(PrismThemeBackdropView())
            .toolbarBackground(.hidden, for: .navigationBar)
            .searchable(text: $searchText, prompt: "Filter bookmarks or history")
            .navigationTitle(selectedSection == 0 ? "Bookmarks" : "History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if selectedSection == 1 && !history.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Clear", role: .destructive) {
                            showClearHistoryConfirm = true
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .confirmationDialog(
                "Clear all browsing history?",
                isPresented: $showClearHistoryConfirm,
                titleVisibility: .visible
            ) {
                Button("Clear All History", role: .destructive) {
                    for entry in history {
                        modelContext.delete(entry)
                    }
                    try? modelContext.save()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .prismThemedSheetChrome()
    }
}
