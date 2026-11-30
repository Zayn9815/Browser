import PrismCore
import SwiftUI

internal struct MediaSettingsView: View {
    @Bindable var store: BrowserStore

    var body: some View {
        List {
            Section {
                Toggle(
                    "Video Detector & PrismPlayer Takeover",
                    isOn: Binding(
                        get: { store.settings.mediaInterceptionEnabled },
                        set: { store.setMediaInterceptionEnabled($0) }
                    )
                )
                .prismGlassListRow()

                Toggle(
                    "Auto-Play Web Videos",
                    isOn: Binding(
                        get: { store.settings.autoPlayVideos },
                        set: { store.setAutoPlayVideos($0) }
                    )
                )
                .prismGlassListRow()

                Toggle(
                    "Auto-Lock Landscape in Fullscreen",
                    isOn: Binding(
                        get: { store.settings.autoLockLandscapeInPlayer },
                        set: { store.setAutoLockLandscapeInPlayer($0) }
                    )
                )
                .prismGlassListRow()
            } footer: {
                Text("When Auto-Lock Landscape in Fullscreen is off, PrismPlayer follows your phone's orientation and respects iOS Portrait Orientation Lock. When enabled, PrismDM detects playable HLS/MP4 streams across frames and upgrades fullscreen playback to the Liquid Glass PrismPlayer.")
            }
        }
        .prismSettingsListStyle()
        .navigationTitle("Media & PrismPlayer")
        .navigationBarTitleDisplayMode(.inline)
    }
}
