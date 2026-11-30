import PrismCore
import SwiftUI

public struct DevToolsElementsTabView: View {
    @Environment(PrismThemeEngine.self) private var themeEngine

    private let sessionStore: DevToolsSessionStore
    @State private var selectorInput: String = ""

    public init(sessionStore: DevToolsSessionStore) {
        self.sessionStore = sessionStore
    }

    public var body: some View {
        let tokens = themeEngine.tokens

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    Task { await sessionStore.toggleElementPicker() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: sessionStore.isElementPickerActive ? "viewfinder.circle.fill" : "viewfinder")
                        Text(sessionStore.isElementPickerActive ? "Tap Page…" : "Pick Element")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .foregroundStyle(sessionStore.isElementPickerActive ? tokens.accentText : tokens.primaryText)
                    .background(
                        Capsule().fill(sessionStore.isElementPickerActive ? tokens.accent : tokens.elevatedSurface)
                    )
                }
                .buttonStyle(.plain)

                TextField("CSS selector (e.g. #main, h1)", text: $selectorInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit {
                        Task { await sessionStore.inspectSelector(selectorInput) }
                    }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            if let element = sessionStore.selectedElement {
                List {
                    Section("Selected Node") {
                        LabeledContent("Selector", value: element.selector)
                            .font(.caption.monospaced())
                        LabeledContent(
                            "Bounds",
                            value: "\(element.boundingRect.width)×\(element.boundingRect.height) @ (\(element.boundingRect.x), \(element.boundingRect.y))"
                        )
                        .font(.caption.monospaced())
                    }
                    .listRowBackground(tokens.plainCellSurface)

                    if !element.computedStyles.isEmpty {
                        Section("Computed Styles") {
                            ForEach(element.computedStyles.keys.sorted(), id: \.self) { prop in
                                LabeledContent(prop, value: element.computedStyles[prop] ?? "")
                                    .font(.caption2.monospaced())
                            }
                        }
                        .listRowBackground(tokens.plainCellSurface)
                    }

                    if !element.attributes.isEmpty {
                        Section("Attributes") {
                            ForEach(element.attributes.keys.sorted(), id: \.self) { attr in
                                LabeledContent(attr, value: element.attributes[attr] ?? "")
                                    .font(.caption2.monospaced())
                            }
                        }
                        .listRowBackground(tokens.plainCellSurface)
                    }

                    Section("Outer HTML") {
                        Text(element.outerHTMLPreview)
                            .font(.caption2.monospaced())
                            .textSelection(.enabled)
                    }
                    .listRowBackground(tokens.plainCellSurface)
                }
                .listStyle(.plain)
            } else {
                Spacer()
                Text("Tap Pick Element and tap any element on the page, or enter a CSS selector above.")
                    .font(.caption)
                    .foregroundStyle(tokens.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                Spacer()
            }
        }
    }
}
