import ParallelDownloader
import PrismCore
import SwiftUI

public struct BrowserSettingsView: View {
    @Bindable public var store: BrowserStore
    @Bindable public var downloadStore: ParallelDownloadStore
    private let onDismiss: (() -> Void)?

    @State private var themeEngine = PrismThemeEngine.shared
    @State private var crashManager = PrismCrashManager.shared
    @State private var warningErrorCount = 0
    @State private var showSignOutConfirm = false

    public init(
        store: BrowserStore,
        downloadStore: ParallelDownloadStore,
        onDismiss: (() -> Void)? = nil
    ) {
        self.store = store
        self.downloadStore = downloadStore
        self.onDismiss = onDismiss
    }

    private var diagnosticsBadgeSummary: String {
        let crashes = crashManager.crashCount
        if crashes > 0 && warningErrorCount > 0 {
            return "\(crashes) crash • \(warningErrorCount) err"
        } else if crashes > 0 {
            return "\(crashes) crash"
        } else if warningErrorCount > 0 {
            return "\(warningErrorCount) err"
        }
        return "Healthy"
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        NavigationStack {
            List {
                googleAccountSection(tokens: tokens)

                Section("Browser") {
                    NavigationLink {
                        ThemesAndAppearanceSettingsView(store: store)
                    } label: {
                        SettingsCategoryRow(
                            title: "Themes & Appearance",
                            systemImage: "paintpalette.fill",
                            badgeColor: tokens.accent,
                            trailingDetail: themeEngine.selectedTheme.displayName
                        )
                    }
                    .prismGlassListRow()

                    NavigationLink {
                        GeneralSettingsView(store: store)
                    } label: {
                        SettingsCategoryRow(
                            title: "General & Browsing",
                            systemImage: "safari.fill",
                            badgeColor: .blue,
                            trailingDetail: store.selectedSearchEngine.displayName
                        )
                    }
                    .prismGlassListRow()

                    NavigationLink {
                        ShieldSettingsView(store: store)
                    } label: {
                        SettingsCategoryRow(
                            title: "Shield & Protection",
                            systemImage: "shield.lefthalf.filled",
                            badgeColor: tokens.accent,
                            trailingDetail: store.globalAdBlockEnabled ? "On" : "Off"
                        )
                    }
                    .prismGlassListRow()

                    NavigationLink {
                        MediaSettingsView(store: store)
                    } label: {
                        SettingsCategoryRow(
                            title: "Media & PrismPlayer",
                            systemImage: "play.rectangle.fill",
                            badgeColor: .purple,
                            trailingDetail: store.settings.mediaInterceptionEnabled ? "On" : "Off"
                        )
                    }
                    .prismGlassListRow()

                    NavigationLink {
                        TabsPerformanceSettingsView(store: store)
                    } label: {
                        SettingsCategoryRow(
                            title: "Tabs & Performance",
                            systemImage: "square.on.square.fill",
                            badgeColor: .teal,
                            trailingDetail: "\(store.settings.maxLiveWebViews) max"
                        )
                    }
                    .prismGlassListRow()
                }

                Section("Engine & Security") {
                    NavigationLink {
                        DownloadsSettingsView(downloadStore: downloadStore)
                    } label: {
                        SettingsCategoryRow(
                            title: "Downloads & Engine",
                            systemImage: "arrow.down.circle.fill",
                            badgeColor: .indigo,
                            trailingDetail: "\(downloadStore.defaultConnectionsPerDownload)x"
                        )
                    }
                    .prismGlassListRow()

                    NavigationLink {
                        PrivacySecuritySettingsView(store: store)
                    } label: {
                        SettingsCategoryRow(
                            title: "Privacy, Security & Data",
                            systemImage: "lock.shield.fill",
                            badgeColor: .green,
                            trailingDetail: store.authService.hasConfiguredPIN ? "PIN Set" : nil
                        )
                    }
                    .prismGlassListRow()

                    NavigationLink {
                        DiagnosticsLogsView(downloadStore: downloadStore)
                    } label: {
                        SettingsCategoryRow(
                            title: "Diagnostics & Logs",
                            systemImage: "waveform.path.ecg.rectangle.fill",
                            badgeColor: crashManager.crashCount > 0 ? .red : .orange,
                            trailingDetail: diagnosticsBadgeSummary
                        )
                    }
                    .prismGlassListRow()

                    NavigationLink {
                        DeveloperModeSettingsView(store: store)
                    } label: {
                        SettingsCategoryRow(
                            title: "Developer Mode & Extensions",
                            systemImage: "puzzlepiece.extension.fill",
                            badgeColor: .purple,
                            trailingDetail: store.settings.developerModeEnabled ? "Dev On" : nil
                        )
                    }
                    .prismGlassListRow()
                }

                Section {
                    NavigationLink {
                        AboutAndLicensesSettingsView()
                    } label: {
                        SettingsCategoryRow(
                            title: "About & Licenses",
                            systemImage: "info.circle.fill",
                            badgeColor: .gray,
                            trailingDetail: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
                        )
                    }
                    .prismGlassListRow()
                }
            }
            .prismSettingsListStyle()
            .navigationTitle("Settings")
            .toolbar {
                if let onDismiss {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { onDismiss() }
                            .fontWeight(.semibold)
                    }
                }
            }
            .onAppear {
                crashManager.refreshSummaries()
                Task {
                    await store.googleAccount.refreshSessionStatus()
                    warningErrorCount = await PrismLogCenter.shared.warningAndErrorCount()
                }
            }
            .confirmationDialog(
                "Sign out of Google?",
                isPresented: $showSignOutConfirm,
                titleVisibility: .visible
            ) {
                Button("Sign Out", role: .destructive) {
                    Task {
                        await store.googleAccount.signOut()
                        store.showToast("Signed out of Google.")
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This signs you out of Google Search, YouTube, Gmail, and Google services across PrismDM.")
            }
        }
    }

    // MARK: - Google Account Section

    private func googleAccountSection(tokens: PrismThemeTokens) -> some View {
        Section {
            if store.googleAccount.isSignedIn, let profile = store.googleAccount.profile {
                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(tokens.accent.gradient)
                            .frame(width: 44, height: 44)
                        Text(profile.initials)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(tokens.accentText)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.displayName)
                            .font(.headline)
                        Text(profile.email)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Label("Signed in across Google services", systemImage: "checkmark.seal.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
                .prismGlassListRow()

                Button {
                    store.presentGoogleSignIn(manageAccount: true)
                } label: {
                    Label("Manage Google Account", systemImage: "person.crop.circle")
                }
                .prismGlassListRow()

                Button("Sign Out of Google", role: .destructive) {
                    showSignOutConfirm = true
                }
                .prismGlassListRow()
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.system(size: 32))
                            .foregroundStyle(tokens.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sign in with Google")
                                .font(.headline)
                            Text("Log in once to stay signed into Google Search, YouTube, Gmail, and websites using Google Sign-In.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button {
                        store.presentGoogleSignIn(manageAccount: false)
                    } label: {
                        HStack {
                            Spacer()
                            Label("Continue with Google", systemImage: "globe")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(tokens.accent)
                }
                .padding(.vertical, 4)
                .prismGlassListRow()
            }
        } header: {
            Text("Account")
        }
    }
}

// MARK: - Shared Settings Row & List Style

internal struct SettingsCategoryRow: View {
    let title: String
    let systemImage: String
    let badgeColor: Color
    var trailingDetail: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(badgeColor.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            Text(title)
                .foregroundStyle(.primary)

            Spacer()

            if let trailingDetail {
                Text(trailingDetail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

internal extension View {
    func prismSettingsListStyle() -> some View {
        self
            .listStyle(.insetGrouped)
            .prismThemedScrollChrome()
            .contentMargins(.bottom, 100, for: .scrollContent)
    }
}
