import PrismCore
import SwiftUI

public struct DevToolsStorageTabView: View {
    @Environment(PrismThemeEngine.self) private var themeEngine

    private let sessionStore: DevToolsSessionStore
    @State private var selectedArea: DevToolsStorageArea = .cookies
    @State private var showAddAlert: Bool = false
    @State private var newKey: String = ""
    @State private var newValue: String = ""

    public init(sessionStore: DevToolsSessionStore) {
        self.sessionStore = sessionStore
    }

    public var body: some View {
        let tokens = themeEngine.tokens

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("Area", selection: $selectedArea) {
                    ForEach(DevToolsStorageArea.allCases) { area in
                        Text(area.title).tag(area)
                    }
                }
                .pickerStyle(.segmented)

                Button {
                    Task { await refreshCurrentArea() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                        .foregroundStyle(tokens.accent)
                }
                .buttonStyle(.plain)

                Button {
                    newKey = ""
                    newValue = ""
                    showAddAlert = true
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.subheadline)
                        .foregroundStyle(tokens.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            Group {
                switch selectedArea {
                case .cookies:
                    cookiesList(tokens: tokens)
                case .localStorage:
                    storageList(items: sessionStore.localStorageItems, tokens: tokens)
                case .sessionStorage:
                    storageList(items: sessionStore.sessionStorageItems, tokens: tokens)
                }
            }
        }
        .task {
            await refreshCurrentArea()
        }
        .onChange(of: selectedArea) { _, _ in
            Task { await refreshCurrentArea() }
        }
        .alert("Add \(selectedArea.title) Entry", isPresented: $showAddAlert) {
            TextField("Key / Name", text: $newKey)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            TextField("Value", text: $newValue)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("Save") {
                Task {
                    guard !newKey.isEmpty else { return }
                    if selectedArea == .cookies {
                        await sessionStore.setCookie(name: newKey, value: newValue)
                    } else {
                        await sessionStore.setWebStorageItem(area: selectedArea, key: newKey, value: newValue)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func cookiesList(tokens: PrismThemeTokens) -> some View {
        if sessionStore.cookies.isEmpty {
            Spacer()
            Text("No cookies for this origin.")
                .font(.caption)
                .foregroundStyle(tokens.secondaryText)
            Spacer()
        } else {
            List {
                ForEach(sessionStore.cookies) { cookie in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(cookie.name)
                                .font(.caption.bold().monospaced())
                                .foregroundStyle(tokens.primaryText)
                            Spacer()
                            Text(cookie.domain)
                                .font(.caption2.monospaced())
                                .foregroundStyle(tokens.tertiaryText)
                        }
                        Text(cookie.value)
                            .font(.caption2.monospaced())
                            .foregroundStyle(tokens.secondaryText)
                            .lineLimit(2)
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            Task { await sessionStore.deleteCookie(cookie) }
                        }
                    }
                    .listRowBackground(tokens.plainCellSurface)
                }
            }
            .listStyle(.plain)
        }
    }

    @ViewBuilder
    private func storageList(items: [DevToolsStorageItem], tokens: PrismThemeTokens) -> some View {
        if items.isEmpty {
            Spacer()
            Text("No items in \(selectedArea.title).")
                .font(.caption)
                .foregroundStyle(tokens.secondaryText)
            Spacer()
        } else {
            List {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.key)
                            .font(.caption.bold().monospaced())
                            .foregroundStyle(tokens.primaryText)
                        Text(item.value)
                            .font(.caption2.monospaced())
                            .foregroundStyle(tokens.secondaryText)
                            .lineLimit(3)
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            Task { await sessionStore.removeWebStorageItem(item) }
                        }
                    }
                    .listRowBackground(tokens.plainCellSurface)
                }
            }
            .listStyle(.plain)
        }
    }

    private func refreshCurrentArea() async {
        if selectedArea == .cookies {
            await sessionStore.refreshCookies()
        } else {
            await sessionStore.refreshWebStorage()
        }
    }
}
