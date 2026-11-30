import PrismCore
import SwiftUI

public struct ExtensionDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable private var coordinator: ExtensionRuntimeCoordinator
    @State private var themeEngine = PrismThemeEngine.shared

    @State private var showUninstallConfirm = false

    private let extensionID: String
    private let isDeveloperMode: Bool
    private let onOpenCodeEditor: (@MainActor (String) -> Void)?
    private let onOpenPopup: (@MainActor (String) -> Void)?

    public init(
        coordinator: ExtensionRuntimeCoordinator,
        extensionID: String,
        isDeveloperMode: Bool,
        onOpenCodeEditor: (@MainActor (String) -> Void)? = nil,
        onOpenPopup: (@MainActor (String) -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.extensionID = extensionID
        self.isDeveloperMode = isDeveloperMode
        self.onOpenCodeEditor = onOpenCodeEditor
        self.onOpenPopup = onOpenPopup
    }

    private var ext: InstalledExtension? {
        coordinator.extensions.first(where: { $0.id == extensionID })
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        NavigationStack {
            Group {
                if let ext {
                    List {
                        Section {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 12) {
                                    Image(systemName: ext.isUnpackedDev ? "hammer.fill" : "puzzlepiece.extension.fill")
                                        .font(.title2)
                                        .foregroundStyle(tokens.accent)
                                        .frame(width: 44, height: 44)
                                        .prismGlassCard(cornerRadius: 12)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(ext.name)
                                            .font(.headline)
                                            .foregroundStyle(tokens.primaryText)
                                        Text("Version \(ext.version)\(ext.author.isEmpty ? "" : " • \(ext.author)")")
                                            .font(.caption)
                                            .foregroundStyle(tokens.secondaryText)
                                    }
                                }

                                if !ext.summary.isEmpty {
                                    Text(ext.summary)
                                        .font(.subheadline)
                                        .foregroundStyle(tokens.secondaryText)
                                }
                            }
                            .padding(.vertical, 4)

                            Toggle("Enabled", isOn: Binding(
                                get: { ext.isEnabled },
                                set: { coordinator.setEnabled($0, for: ext.id) }
                            ))

                            Toggle("Allow in Private / Incognito Tabs", isOn: Binding(
                                get: { ext.allowInIncognito },
                                set: { coordinator.setAllowInIncognito($0, for: ext.id) }
                            ))
                        }
                        .prismGlassListRow()

                        Section("Site Access") {
                            Picker("Host Access", selection: Binding(
                                get: { ext.hostAccessMode },
                                set: { coordinator.setHostAccessMode($0, for: ext.id) }
                            )) {
                                ForEach(HostAccessMode.allCases) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }

                            if !ext.matchPatterns.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Match Patterns")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(tokens.secondaryText)
                                    ForEach(ext.matchPatterns, id: \.self) { pattern in
                                        Text(pattern)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(tokens.primaryText)
                                    }
                                }
                            }
                        }
                        .prismGlassListRow()

                        if !ext.grants.isEmpty || !ext.connectDomains.isEmpty {
                            Section("Sandbox Capabilities & @connect") {
                                if !ext.grants.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Granted APIs")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(tokens.secondaryText)
                                        Text(ext.grants.joined(separator: ", "))
                                            .font(.caption.monospaced())
                                            .foregroundStyle(tokens.primaryText)
                                    }
                                }

                                if !ext.connectDomains.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Allowed Cross-Origin @connect Domains")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(tokens.secondaryText)
                                        ForEach(ext.connectDomains, id: \.self) { domain in
                                            Text(domain)
                                                .font(.caption.monospaced())
                                                .foregroundStyle(tokens.primaryText)
                                        }
                                    }
                                }
                            }
                            .prismGlassListRow()
                        }

                        if ext.hasPopup || isDeveloperMode {
                            Section("Actions") {
                                if ext.hasPopup, let onOpenPopup {
                                    Button {
                                        onOpenPopup(ext.id)
                                    } label: {
                                        Label("Open Extension Popup", systemImage: "rectangle.portrait.and.arrow.right")
                                    }
                                }
                                if isDeveloperMode, let onOpenCodeEditor {
                                    Button {
                                        onOpenCodeEditor(ext.id)
                                    } label: {
                                        Label("Edit Source in Code Editor", systemImage: "chevron.left.forwardslash.chevron.right")
                                    }
                                }
                            }
                            .prismGlassListRow()
                        }

                        Section {
                            Button("Uninstall Extension", role: .destructive) {
                                showUninstallConfirm = true
                            }
                        }
                        .prismGlassListRow()
                    }
                    .listStyle(.insetGrouped)
                    .prismThemedScrollChrome()
                } else {
                    ContentUnavailableView("Extension Not Found", systemImage: "puzzlepiece.extension")
                }
            }
            .navigationTitle(ext?.name ?? "Extension")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .confirmationDialog(
                "Uninstall \(ext?.name ?? "Extension")?",
                isPresented: $showUninstallConfirm,
                titleVisibility: .visible
            ) {
                Button("Uninstall", role: .destructive) {
                    Task {
                        try? await coordinator.uninstall(extensionID: extensionID)
                        dismiss()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .prismThemedSheetChrome()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
