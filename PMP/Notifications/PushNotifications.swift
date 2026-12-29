import UIKit
import UserNotifications

/// The app's tabs, so a tapped notification can open the right one.
enum AppTab: Hashable {
    case today, work, jobs, home, repairs, search, inbox, account
}

/// The one thing a notification is about, as the tab that shows it and what to open there.
enum Route: Hashable {
    case job(String)
    case request(String)
    case lease(String)
    /// The provider's own marketplace account: the platform's review of it.
    case marketplace
    /// A credit and background check waiting for the applicant ("/homes/screenings/{id}").
    case screening(String)
    /// A property owner's statements and payments ("/my-properties").
    case ownerAccount

    var tab: AppTab {
        switch self {
        case .job: .jobs
        case .request: .repairs
        case .lease: .home
        case .marketplace: .jobs
        case .screening: .today
        case .ownerAccount: .today
        }
    }
}

/// What push needs from the system: the phone's device token from Apple, banners while the app is
/// open, and taps on a notification (each carries the `link` of what it is about).
final class PushDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Set by the app once its model exists; a notification tapped to launch the app waits for it.
    weak var model: AppModel? {
        didSet {
            if let model, let pending {
                self.pending = nil
                model.open(link: pending.link, orgId: pending.orgId)
            }
        }
    }
    private var pending: (link: String?, orgId: String?)?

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

    /// While the app is open: show it as a banner anyway, and update the inbox's number.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        await MainActor.run { self.model?.refreshUnread() }
        return [.banner, .list, .sound]
    }

    /// Tapped: open what it is about.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let link = info["link"] as? String
        let orgId = info["orgId"] as? String
        await MainActor.run {
            if let model = self.model { model.open(link: link, orgId: orgId) } else { self.pending = (link, orgId) }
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

    /// What a notification's link is about: "/work-orders/{id}", "/service-requests/{id}",
    /// "/leases/{id}" and "/leases/{id}/balance" or "/charges" (the lease shows both), "/marketplace/me" and "/my-properties".
    static func route(for link: String?) -> Route? {
        guard let link, let path = URLComponents(string: link)?.path else { return nil }
        let parts = path.split(separator: "/").map(String.init)
        if parts == ["marketplace", "me"] { return .marketplace }
        if parts == ["my-properties"] { return .ownerAccount }
        if parts.count == 3, parts[0] == "homes", parts[1] == "screenings", !parts[2].isEmpty { return .screening(parts[2]) }
        guard parts.count >= 2, !parts[1].isEmpty else { return nil }
        switch parts[0] {
        case "work-orders": return .job(parts[1])
        case "service-requests": return .request(parts[1])
        case "leases": return .lease(parts[1])
        default: return nil
        }
    }

    /// Which tab shows what a notification's link is about.
    static func tab(for link: String?) -> AppTab? { route(for: link)?.tab }
}
