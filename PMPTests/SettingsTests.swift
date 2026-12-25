import Foundation
import Testing
@testable import PMP

/// Notification settings and a tenant's notice.
struct SettingsTests {

    @Test func whatTheAppDoesNotShowIsKept() throws {
        let json = """
            {"email":null,"phone":"+13125550100","timeZone":"America/Chicago","quietStart":"22:30:00","quietEnd":"07:00:00",
             "muted":["PRODUCT"],"pushEnabled":true,"onCall":false}
            """
        var s = try JSONDecoder().decode(NotificationSettings.self, from: Data(json.utf8))
        #expect(!s.receives("PRODUCT") && s.receives("REMINDER"))
        s.setReceives("PRODUCT", true)
        s.setReceives("REMINDER", false)
        s.setReceives("REMINDER", false)
        #expect(s.muted == ["REMINDER"])
        #expect(s.phone == "+13125550100")
        let start = try #require(NotificationSettings.time(s.quietStart))
        #expect(NotificationSettings.text(start) == "22:30")
        #expect(NotificationSettings.time(nil) == nil)
    }

    @Test func aNoticeIsForADayFromTodayToTheLeasesLast() throws {
        let now = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 15)))
        let open = MoveOutNoticeView.days(from: "2026-07-01", to: "2027-06-30", now: now)
        #expect(Format.today(open.lowerBound) == "2026-12-25")
        #expect(Format.today(open.upperBound) == "2027-06-30")
        // Past its end already: one day, never a backwards range
        let over = MoveOutNoticeView.days(from: "2025-01-01", to: "2025-12-31", now: now)
        #expect(over.lowerBound == over.upperBound)
    }
}
