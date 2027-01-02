import UIKit
import UserNotifications

/// Which way the reader may turn, for reading in bed or keeping two-page spreads.
enum ReaderRotation: String, CaseIterable, Identifiable, Sendable {
    case automatic, portrait, landscape

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "Follow the device"
        case .portrait: return "Upright"
        case .landscape: return "Sideways"
        }
    }

    /// Nil leaves it to the device.
    var mask: UIInterfaceOrientationMask? {
        switch self {
        case .automatic: return nil
        case .portrait: return .portrait
        case .landscape: return .landscape
        }
    }
}

/// Applies the reader's rotation while at least one reader is open.
@MainActor
final class RotationLock {
    static let shared = RotationLock()

    private var openReaders = 0
    private var rotation = ReaderRotation.automatic

    var mask: UIInterfaceOrientationMask? { openReaders > 0 ? rotation.mask : nil }

    /// When the reader switches to another site, the new one opens before the old one closes, hence the count.
    func readerOpened(_ rotation: ReaderRotation) {
        openReaders += 1
        change(to: rotation)
    }

    func readerClosed() {
        openReaders = max(0, openReaders - 1)
        apply()
    }

    func change(to rotation: ReaderRotation) {
        self.rotation = rotation
        apply()
    }

    private func apply() {
        #if !targetEnvironment(macCatalyst)
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                var top = window.rootViewController
                while let controller = top {
                    controller.setNeedsUpdateOfSupportedInterfaceOrientations()
                    top = controller.presentedViewController
                }
            }
            if let mask { scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) }
        }
        #endif
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Set before launch ends, or the tap that started the app is lost.
        UNUserNotificationCenter.current().delegate = self
        ChapterAlerts.registerActions()
        return true
    }

    #if !targetEnvironment(macCatalyst)
    /// Lets the menu on the app's icon reach the app, also when a choice there starts it.
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { QuickActions.open(item) }
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        if session.role == .windowApplication { configuration.delegateClass = QuickActionScene.self }
        return configuration
    }
    #endif

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo, action = response.actionIdentifier
        if let route = ChapterAlerts.route(action: action, userInfo: info) {
            await MainActor.run { AppRouter.shared.pending = route }
        } else if let key = info["mangaKey"] as? String, let chapters = info["chapters"] as? [String] {
            await MainActor.run { ChapterAlerts.perform(action, mangaKey: key, chapterIDs: chapters) }
            await ChapterAlerts.shared.updateBadge(LibraryStore.shared.totalNewChapters)
            // iOS may stop the app as soon as this returns.
            BackgroundSaver.flushAll()
        }
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        RotationLock.shared.mask ?? (UIDevice.current.userInterfaceIdiom == .phone ? .allButUpsideDown : .all)
    }
}
