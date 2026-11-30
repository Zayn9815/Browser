import PrismCore
import SwiftUI

public struct DevToolsOverridesTabView: View {
    @Environment(PrismThemeEngine.self) private var themeEngine

    private let sessionStore: DevToolsSessionStore
    @Binding private var settings: BrowserSettingsSnapshot
    private let onReloadPage: () -> Void

    public init(
        sessionStore: DevToolsSessionStore,
        settings: Binding<BrowserSettingsSnapshot>,
        onReloadPage: @escaping () -> Void = {}
    ) {
        self.sessionStore = sessionStore
        self._settings = settings
        self.onReloadPage = onReloadPage
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        @Bindable var store = sessionStore

        Form {
            Section("User-Agent Override") {
                Picker("Preset", selection: $store.overrides.userAgentPreset) {
                    ForEach(DevToolsUserAgentPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .onChange(of: store.overrides.userAgentPreset) { _, _ in
                    sessionStore.applyUserAgentOverride()
                }

                TextField("Custom User-Agent (optional)", text: $store.overrides.customUserAgent)
                    .font(.caption.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit {
                        sessionStore.applyUserAgentOverride()
                    }

                Button("Apply & Reload Tab") {
                    sessionStore.applyUserAgentOverride()
                    onReloadPage()
                }
                .foregroundStyle(tokens.accent)
            }

            Section("DevTools & Inspector") {
                Toggle("Preserve Logs on Navigate", isOn: $settings.devToolsPreserveLogsOnNavigate)
                    .onChange(of: settings.devToolsPreserveLogsOnNavigate) { _, newValue in
                        sessionStore.preserveLogsOnNavigate = newValue
                    }

                Toggle("Safari Web Inspector (isInspectable)", isOn: $settings.webInspectorEnabled)

                Toggle("Auto-Watch Unpacked Extensions", isOn: $settings.autoWatchUnpackedExtensions)
            }

            Section("Quick Page Overrides") {
                Toggle("Disable JavaScript (Global)", isOn: $settings.blockJavaScript)
                Toggle("Disable Cache", isOn: $store.overrides.disableCache)
            }
        }
        .scrollContentBackground(.hidden)
    }
}
