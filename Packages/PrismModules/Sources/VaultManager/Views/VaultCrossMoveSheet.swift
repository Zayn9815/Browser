import PrismCore
import SwiftUI

internal struct VaultCrossMoveSheet: View {
    let isPrivateMode: Bool
    let entries: [VaultEntryItem]
    let accentColor: Color
    let onSelectItem: (VaultEntryItem) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if entries.isEmpty {
                    ContentUnavailableView(
                        isPrivateMode ? "Files Vault is Empty" : "Private Vault is Empty",
                        systemImage: "folder"
                    )
                    .prismGlassListRow()
                } else {
                    ForEach(entries) { item in
                        Button {
                            onSelectItem(item)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: VaultBrowserViewModel.iconName(for: item))
                                    .foregroundStyle(accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(item.isDirectory
                                        ? "Folder"
                                        : ByteCountFormatter.string(fromByteCount: item.byteSize, countStyle: .file))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .prismGlassListRow()
                    }
                }
            }
            .listStyle(.insetGrouped)
            .prismThemedScrollChrome()
            .navigationTitle(isPrivateMode ? "Move from Files Vault" : "Move from Private Vault")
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
