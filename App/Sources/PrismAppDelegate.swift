import ParallelDownloader
import PrismCore
import PrismPlayer
import UIKit

private final class BackgroundCompletionBox: @unchecked Sendable {
    private let handler: () -> Void
    private var hasInvoked = false

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    @MainActor
    func invoke() {
        guard !hasInvoked else { return }
        hasInvoked = true
        handler()
    }
}

@MainActor
public final class PrismAppDelegate: NSObject, UIApplicationDelegate {
    public static var orientationMask: UIInterfaceOrientationMask {
        get { OrientationLockController.shared.supportedMask }
        set {
            if newValue == .portrait {
                OrientationLockController.shared.lockPortrait()
            } else if newValue == .landscapeRight || newValue == .landscapeLeft || newValue == .landscape {
                OrientationLockController.shared.lockLandscape()
            } else {
                OrientationLockController.shared.restoreDefaultOrientations()
            }
        }
    }

    public func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        PrismCrashManager.shared.install()
        PrismLogCenter.record(.info, category: .app, "PrismDM launched (iOS 26 arm64).")
        return true
    }

    public func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        Self.orientationMask
    }

    public func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        let box = BackgroundCompletionBox(completionHandler)
        ParallelDownloadBackgroundRelay.handleEvents(identifier: identifier) {
            Task { @MainActor in
                box.invoke()
            }
        }
    }

    public func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
        PrismLogCenter.record(.warning, category: .app, "Received iOS memory warning.")
    }
}
