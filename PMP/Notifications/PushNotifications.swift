import UIKit
import UserNotifications

/// The app's tabs, so a tapped notification can open the right one.
enum AppTab: Hashable {
    case jobs, home, repairs, account
}

/// What push needs from the system: the phone's device token from Apple, banners while the app is
/// open, and taps on a notification (each carries the `link` of what it is about).
final class PushDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Set by the app once its model exists; a notification tapped to launch the app waits for it.
    weak var model: AppModel? {
        didSet {
            if let model, let link = pendingLink {
                pendingLink = nil
                model.open(link: link)
            }
        }
    }
    private var pendingLink: String?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        model?.pushTokenReceived(Push.hex(deviceToken))
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // The simulator without a push setup, or no Push Notifications capability in the signing: in-app inbox only
        print("Push registration failed: \(error.localizedDescription)")
    }

    /// While the app is open: show it as a banner anyway.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// Tapped: open what it is about.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let link = response.notification.request.content.userInfo["link"] as? String
        await MainActor.run {
            if let model = self.model { model.open(link: link) } else { self.pendingLink = link }
        }
    }
}

enum Push {
    /// Apple's device token as the API stores it: lowercase hex.
    static func hex(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }

    /// Development builds get their pushes from Apple's sandbox; TestFlight and App Store builds from production.
    static var environment: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    /// Which tab shows what a notification's link is about.
    static func tab(for link: String?) -> AppTab? {
        guard let link, let path = URLComponents(string: link)?.path else { return nil }
        if path.hasPrefix("/work-orders") || path.hasPrefix("/jobs") { return .jobs }
        if path.hasPrefix("/service-requests") || path.hasPrefix("/requests") { return .repairs }
        if path.hasPrefix("/leases") { return .home }
        return nil
    }
}
