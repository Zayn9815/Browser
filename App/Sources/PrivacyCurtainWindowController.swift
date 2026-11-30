import PrismCore
import SwiftUI
import UIKit

@MainActor
public final class PrivacyCurtainWindowController {
    public static let shared = PrivacyCurtainWindowController()

    public var isEnabled: Bool = true {
        didSet {
            if !isEnabled {
                hideCurtain()
            }
        }
    }

    private var curtainWindow: UIWindow?
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        let resignObserver = center.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.showCurtain()
            }
        }
        let activeObserver = center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.hideCurtain()
            }
        }
        observers = [resignObserver, activeObserver]
    }

    public func showCurtain() {
        guard isEnabled else {
            hideCurtain()
            return
        }
        guard let scene = activeWindowScene() else { return }

        let window: UIWindow
        if let existing = curtainWindow, existing.windowScene === scene {
            window = existing
        } else {
            let overlay = UIWindow(windowScene: scene)
            overlay.windowLevel = .alert + 1
            overlay.backgroundColor = .clear
            overlay.isUserInteractionEnabled = false
            let host = UIHostingController(rootView: PrivacyCurtainOverlayView())
            host.view.backgroundColor = .clear
            overlay.rootViewController = host
            curtainWindow = overlay
            window = overlay
        }

        // Reveal without makeKeyAndVisible() so we never steal key-window status or dismiss sheets/Face ID
        window.isHidden = false
    }

    public func hideCurtain() {
        curtainWindow?.isHidden = true
    }

    private func activeWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
            ?? scenes.first
    }
}

private struct PrivacyCurtainOverlayView: View {
    @State private var themeEngine = PrismThemeEngine.shared

    var body: some View {
        let tokens = themeEngine.tokens
        ZStack {
            PrismThemeBackdropView()
            VStack(spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(tokens.accent)
                Text("PrismDM")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(tokens.primaryText)
            }
            .padding(28)
            .prismGlassCard(cornerRadius: 24, prominent: true)
        }
        .ignoresSafeArea()
        .preferredColorScheme(tokens.preferredColorScheme)
    }
}
