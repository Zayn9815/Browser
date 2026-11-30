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
    private var curtainViewController: PrivacyCurtainViewController?
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default

        // Show ONLY on true backgrounding (didEnterBackground), NEVER on willResignActive.
        // Tapping "Passwords" on the iOS keyboard triggers Face ID / system AutoFill modal,
        // which fires willResignActive (.inactive) without entering background. Showing a
        // UIWindow on willResignActive collides with and can crash or dismiss system AutoFill.
        let backgroundObserver = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.showCurtain()
            }
        }

        let foregroundObserver = center.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.hideCurtain()
            }
        }

        let activeObserver = center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.hideCurtain()
            }
        }

        let disconnectObserver = center.addObserver(
            forName: UIScene.didDisconnectNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let disconnectedObjectID = (notification.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let disconnectedObjectID, let currentScene = self.curtainWindow?.windowScene else { return }
                if ObjectIdentifier(currentScene) == disconnectedObjectID {
                    self.tearDownCurtainWindow()
                }
            }
        }

        observers = [backgroundObserver, foregroundObserver, activeObserver, disconnectObserver]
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
            curtainViewController?.applyTheme(PrismThemeEngine.shared.tokens)
        } else {
            tearDownCurtainWindow()
            let overlay = UIWindow(windowScene: scene)
            // Keep below system alerts, keyboard, Face ID, and Passwords AutoFill overlays
            overlay.windowLevel = .normal + 1
            overlay.backgroundColor = .clear
            overlay.isUserInteractionEnabled = false
            let controller = PrivacyCurtainViewController()
            controller.applyTheme(PrismThemeEngine.shared.tokens)
            overlay.rootViewController = controller
            curtainWindow = overlay
            curtainViewController = controller
            window = overlay
        }

        // Reveal without makeKeyAndVisible() so we never steal key-window status or disrupt system sheets
        window.isHidden = false
    }

    public func hideCurtain() {
        curtainWindow?.isHidden = true
    }

    private func tearDownCurtainWindow() {
        curtainWindow?.isHidden = true
        curtainWindow?.rootViewController = nil
        curtainWindow = nil
        curtainViewController = nil
    }

    private func activeWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
            ?? scenes.first(where: { $0.activationState == .background })
            ?? scenes.first
    }
}

/// Pure UIKit privacy curtain controller to avoid spawning a second SwiftUI/Metal
/// render pipeline during didEnterBackground (where GPU submissions are restricted).
@MainActor
private final class PrivacyCurtainViewController: UIViewController {
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let cardView = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()

        blurView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(blurView)

        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.layer.cornerRadius = 24
        cardView.layer.cornerCurve = .continuous
        cardView.layer.borderWidth = 1

        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 42, weight: .semibold)
        iconView.image = UIImage(systemName: "lock.shield.fill", withConfiguration: symbolConfig)
        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.text = "PrismDM"
        titleLabel.font = UIFont.preferredFont(forTextStyle: .title2)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textAlignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        cardView.addSubview(stack)
        view.addSubview(cardView)

        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: view.topAnchor),
            blurView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            blurView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            cardView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            stack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 28),
            stack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -28),
            stack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -32),
        ])

        applyTheme(PrismThemeEngine.shared.tokens)
    }

    func applyTheme(_ tokens: PrismThemeTokens) {
        overrideUserInterfaceStyle = tokens.isLight ? .light : .dark
        view.backgroundColor = UIColor(tokens.canvasTop)
        blurView.effect = UIBlurEffect(style: tokens.isLight ? .systemUltraThinMaterialLight : .systemUltraThinMaterialDark)
        cardView.backgroundColor = UIColor(tokens.cardSurface).withAlphaComponent(0.88)
        cardView.layer.borderColor = UIColor(tokens.glassStroke).withAlphaComponent(0.35).cgColor
        iconView.tintColor = UIColor(tokens.accent)
        titleLabel.textColor = UIColor(tokens.primaryText)
    }
}
