import PrismCore
import SwiftUI

internal struct VaultFolderPickerSheet: View {
    let item: VaultEntryItem
    let isPrivateMode: Bool
    let availableFolders: [VaultEntryItem]
    let onSelectFolder: (String) -> Void
    let onMoveAcrossVaults: () -> Void
    let onCancel: () -> Void

    private var eligibleFolders: [VaultEntryItem] {
        availableFolders.filter {
            $0.relativePath != item.relativePath && !$0.relativePath.hasPrefix(item.relativePath + "/")
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Move Within \(isPrivateMode ? "Private Vault" : "Files Vault")") {
                    Button {
                        onSelectFolder("")
                    } label: {
                        Label("Vault Root", systemImage: "internaldrive")
                    }
                    .prismGlassListRow()

                    ForEach(eligibleFolders) { folder in
                        Button {
                            onSelectFolder(folder.relativePath)
                        } label: {
                            Label(folder.relativePath, systemImage: "folder.fill")
                        }
                        .prismGlassListRow()
                    }
                }

                Section("Move Across Vaults") {
                    Button {
                        onMoveAcrossVaults()
                    } label: {
                        Label(
                            item.isPrivate ? "Move to Files Vault" : "Move to Private Vault",
                            systemImage: item.isPrivate ? "folder.badge.person.crop" : "lock.shield.fill"
                        )
                    }
                    .prismGlassListRow()
                }
            }
            .listStyle(.insetGrouped)
            .prismThemedScrollChrome()
            .navigationTitle("Move “\(item.name)”")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", action: onCancel)
                        .fontWeight(.semibold)
                }
            }
        }
        .prismThemedSheetChrome()
        .presentationDetents([.medium, .large])
    }
}
