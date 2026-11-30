import SwiftUI
import UIKit
import WebKit

public enum ReaderTheme: String, CaseIterable, Identifiable, Sendable {
    case obsidian = "Obsidian"
    case sepia = "Sepia"
    case paper = "Paper"

    public var id: String { rawValue }

    var backgroundHex: String {
        switch self {
        case .obsidian: return "#0A0A0F"
        case .sepia: return "#F5EEDB"
        case .paper: return "#FFFFFF"
        }
    }

    var textHex: String {
        switch self {
        case .obsidian: return "#ECEDF2"
        case .sepia: return "#3B2F23"
        case .paper: return "#16161B"
        }
    }

    var secondaryHex: String {
        switch self {
        case .obsidian: return "#9A9DAD"
        case .sepia: return "#786552"
        case .paper: return "#63636D"
        }
    }

    var uiBackgroundColor: UIColor {
        switch self {
        case .obsidian:
            return UIColor(red: 10.0 / 255.0, green: 10.0 / 255.0, blue: 15.0 / 255.0, alpha: 1.0)
        case .sepia:
            return UIColor(red: 245.0 / 255.0, green: 238.0 / 255.0, blue: 219.0 / 255.0, alpha: 1.0)
        case .paper:
            return .white
        }
    }
}

public struct ReaderModeSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let article: ExtractedReaderArticle
    private let onOpenLink: (@MainActor (URL) -> Void)?

    @AppStorage("prismdm.v1.readerTheme") private var themeRawValue: String = ReaderTheme.obsidian.rawValue
    @AppStorage("prismdm.v1.readerFontSize") private var fontSizePoints: Double = 18

    private var theme: ReaderTheme {
        ReaderTheme(rawValue: themeRawValue) ?? .obsidian
    }

    public init(
        article: ExtractedReaderArticle,
        onOpenLink: (@MainActor (URL) -> Void)? = nil
    ) {
        self.article = article
        self.onOpenLink = onOpenLink
    }

    public var body: some View {
        NavigationStack {
            ReaderHTMLWebView(
                articleID: article.id,
                initialHTML: initialRenderedHTML,
                sourceURL: article.sourceURL,
                theme: theme,
                fontSizePoints: fontSizePoints,
                onOpenLink: onOpenLink
            )
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(article.siteName.isEmpty ? "Reader Mode" : article.siteName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Section("Text Size (\(Int(fontSizePoints))pt)") {
                            Button {
                                fontSizePoints = max(14, fontSizePoints - 2)
                            } label: {
                                Label("Smaller Text", systemImage: "textformat.size.smaller")
                            }
                            .disabled(fontSizePoints <= 14)

                            Button {
                                fontSizePoints = min(28, fontSizePoints + 2)
                            } label: {
                                Label("Larger Text", systemImage: "textformat.size.larger")
                            }
                            .disabled(fontSizePoints >= 28)

                            if fontSizePoints != 18 {
                                Button {
                                    fontSizePoints = 18
                                } label: {
                                    Label("Reset Text Size", systemImage: "arrow.counterclockwise")
                                }
                            }
                        }

                        Section("Theme") {
                            ForEach(ReaderTheme.allCases) { option in
                                Button {
                                    themeRawValue = option.rawValue
                                } label: {
                                    if option == theme {
                                        Label(option.rawValue, systemImage: "checkmark")
                                    } else {
                                        Text(option.rawValue)
                                    }
                                }
                            }
                        }
                    } label: {
                        Text("Aa")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityLabel("Reader Appearance")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private var initialRenderedHTML: String {
        let escapedTitle = escapeHTML(article.title)
        let escapedByline = escapeHTML(article.byline)
        let escapedSite = escapeHTML(article.siteName)
        return """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=2.0">
          <style>
            :root {
              color-scheme: \(theme == .obsidian ? "dark" : "light");
              --reader-bg: \(theme.backgroundHex);
              --reader-text: \(theme.textHex);
              --reader-secondary: \(theme.secondaryHex);
              --reader-font-size: \(Int(fontSizePoints))px;
            }
            html, body {
              background: var(--reader-bg);
            }
            body {
              margin: 0;
              padding: 20px 20px 56px 20px;
              background: var(--reader-bg);
              color: var(--reader-text);
              font-family: -apple-system, BlinkMacSystemFont, "New York", Georgia, serif;
              font-size: var(--reader-font-size);
              line-height: 1.65;
              word-wrap: break-word;
            }
            header {
              margin-bottom: 24px;
              padding-bottom: 16px;
              border-bottom: 1px solid rgba(128,128,140,0.28);
            }
            .site {
              font-family: -apple-system, sans-serif;
              font-size: 12px;
              font-weight: 600;
              letter-spacing: 0.06em;
              text-transform: uppercase;
              color: #DC143C;
              margin-bottom: 8px;
            }
            h1 {
              font-size: 1.65em;
              line-height: 1.22;
              margin: 0 0 10px 0;
            }
            .byline {
              font-family: -apple-system, sans-serif;
              font-size: 13px;
              color: var(--reader-secondary);
            }
            img, figure {
              max-width: 100%;
              height: auto;
              border-radius: 12px;
            }
            pre, code {
              font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
              font-size: 0.88em;
              overflow-x: auto;
            }
            blockquote {
              border-left: 3px solid #DC143C;
              margin-left: 0;
              padding-left: 14px;
              color: var(--reader-secondary);
            }
            a { color: #DC143C; }
          </style>
        </head>
        <body>
          <header>
            <div class="site">\(escapedSite)</div>
            <h1>\(escapedTitle)</h1>
            \(escapedByline.isEmpty ? "" : "<div class=\"byline\">\(escapedByline)</div>")
          </header>
          <article>\(article.contentHTML)</article>
        </body>
        </html>
        """
    }

    private func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

private struct ReaderHTMLWebView: UIViewRepresentable {
    let articleID: UUID
    let initialHTML: String
    let sourceURL: URL?
    let theme: ReaderTheme
    let fontSizePoints: Double
    let onOpenLink: (@MainActor (URL) -> Void)?

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = true
        webView.backgroundColor = theme.uiBackgroundColor
        webView.scrollView.backgroundColor = theme.uiBackgroundColor
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onOpenLink = onOpenLink

        if context.coordinator.loadedArticleID != articleID {
            context.coordinator.loadedArticleID = articleID
            context.coordinator.lastTheme = theme
            context.coordinator.lastFontSizePoints = fontSizePoints
            webView.backgroundColor = theme.uiBackgroundColor
            webView.scrollView.backgroundColor = theme.uiBackgroundColor
            webView.loadHTMLString(initialHTML, baseURL: sourceURL)
            return
        }

        if context.coordinator.lastTheme != theme || context.coordinator.lastFontSizePoints != fontSizePoints {
            context.coordinator.lastTheme = theme
            context.coordinator.lastFontSizePoints = fontSizePoints
            webView.backgroundColor = theme.uiBackgroundColor
            webView.scrollView.backgroundColor = theme.uiBackgroundColor
            let colorScheme = theme == .obsidian ? "dark" : "light"
            let js = """
            (function() {
              var root = document.documentElement;
              root.style.colorScheme = '\(colorScheme)';
              root.style.setProperty('--reader-bg', '\(theme.backgroundHex)');
              root.style.setProperty('--reader-text', '\(theme.textHex)');
              root.style.setProperty('--reader-secondary', '\(theme.secondaryHex)');
              root.style.setProperty('--reader-font-size', '\(Int(fontSizePoints))px');
            })();
            """
            webView.evaluateJavaScript(js, in: nil, in: .defaultClient) { _ in }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onOpenLink: onOpenLink)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedArticleID: UUID?
        var lastTheme: ReaderTheme?
        var lastFontSizePoints: Double?
        var onOpenLink: (@MainActor (URL) -> Void)?

        init(onOpenLink: (@MainActor (URL) -> Void)?) {
            self.onOpenLink = onOpenLink
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(),
               ["http", "https"].contains(scheme) {
                onOpenLink?(url)
                return .cancel
            }
            return .allow
        }
    }
}
