import Foundation

/// Where this person's messages go and when, for the organization chosen. Saving replaces all of it, so
/// what the app does not show (the phone number) goes back as it came.
struct NotificationSettings: Codable, Hashable {
    var email: String?
    var phone: String?
    var timeZone: String
    var quietStart: String?          // "22:00:00"
    var quietEnd: String?
    var muted: [String]
    var pushEnabled: Bool
    var onCall: Bool

    /// What applies until the first save, with the account's own email filled in.
    static func first(email: String?) -> NotificationSettings {
        NotificationSettings(email: email, phone: nil, timeZone: TimeZone.current.identifier, quietStart: nil, quietEnd: nil,
                             muted: [], pushEnabled: true, onCall: false)
    }

    func receives(_ kind: String) -> Bool { !muted.contains(kind) }

    mutating func setReceives(_ kind: String, _ on: Bool) {
        muted.removeAll { $0 == kind }
        if !on { muted.append(kind) }
    }

    /// "22:00" or "22:00:00" as today at that time, for a time picker; and back.
    static func time(_ text: String?) -> Date? {
        let parts = (text ?? "").split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: .now)
    }

    static func text(_ time: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

extension PMPService {
    /// Nil until something was saved (the API answers 404): the defaults apply.
    func notificationSettings() async throws -> NotificationSettings? {
        do {
            return try await api.get("/v1/me/notification-preferences") as NotificationSettings
        } catch let error as APIError where error.status == 404 {
            return nil
        }
    }

    func save(_ settings: NotificationSettings) async throws -> NotificationSettings {
        try await api.put("/v1/me/notification-preferences", body: settings)
    }

    /// A tenant's notice: the day they move out, within the lease.
    func giveNotice(leaseId: String, moveOutDate: String) async throws -> Lease {
        struct Body: Encodable { let moveOutDate: String }
        return try await api.post("/v1/leases/\(leaseId)/notice", body: Body(moveOutDate: moveOutDate))
    }
}
