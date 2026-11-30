import PrismCore
import SwiftUI
import WebKit

public struct ExtensionPopupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable private var coordinator: ExtensionRuntimeCoordinator
    @State private var themeEngine = PrismThemeEngine.shared

    private let extensionID: String

    public init(
        coordinator: ExtensionRuntimeCoordinator,
        extensionID: String
    ) {
        self.coordinator = coordinator
        self.extensionID = extensionID
    }

    private var ext: InstalledExtension? {
        coordinator.extensions.first(where: { $0.id == extensionID })
    }

    public var body: some View {
        NavigationStack {
            Group {
                if let ext, let popupURL = ext.popupURL {
                    ExtensionPopupWebView(
                        popupURL: popupURL,
                        schemeHandler: coordinator.schemeHandler
                    )
                    .ignoresSafeArea(edges: .bottom)
                } else {
                    ContentUnavailableView(
                        "Popup Unavailable",
                        systemImage: "rectangle.slash",
                        description: Text("This extension does not provide a popup page.")
                    )
                }
            }
            .navigationTitle(ext?.name ?? "Extension Popup")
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

private struct ExtensionPopupWebView: UIViewRepresentable {
    let popupURL: URL
    let schemeHandler: ExtensionSchemeHandler

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(schemeHandler, forURLScheme: "prism-ext")
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.load(URLRequest(url: popupURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
