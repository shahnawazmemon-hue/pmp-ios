import Foundation
import Testing
@testable import PMP

/// Following a repair: decoding where the job stands, and the times a provider offers.
@MainActor
struct TrackingTests {

    @Test func onTheWayWithAPositionIsFollowed() throws {
        let json = #"""
        {"workOrderId":"w1","status":"ACCEPTED","onTheWayAt":"2026-12-17T10:00:00Z","latitude":40.005,"longitude":-82.99,
         "positionAt":"2026-12-17T10:01:00Z","distanceKm":4.9,"etaMinutes":11,"propertyLatitude":39.96,"propertyLongitude":-82.99}
        """#
        let tracking = try JSONDecoder().decode(Tracking.self, from: Data(json.utf8))
        #expect(tracking.following)
        #expect(tracking.etaMinutes == 11)
    }

    @Test func arrivedIsNoLongerFollowed() throws {
        let json = #"""
        {"workOrderId":"w1","status":"IN_PROGRESS","onTheWayAt":"2026-12-17T10:00:00Z","arrivedAt":"2026-12-17T10:12:00Z",
         "propertyLatitude":39.96,"propertyLongitude":-82.99}
        """#
        let tracking = try JSONDecoder().decode(Tracking.self, from: Data(json.utf8))
        #expect(!tracking.following)
        #expect(tracking.latitude == nil)
    }

    @Test func suggestedTimesAreTomorrowAndTheDayAfter() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 21))!
        let times = OfferTimesSheet.suggestions(now: now, calendar: calendar)
        let parts = times.map { calendar.dateComponents([.day, .hour], from: $0) }
        #expect(parts.map(\.day) == [18, 18, 19])
        #expect(parts.map(\.hour) == [9, 13, 9])
    }

    @Test func aWindowReadsAsOneDayAndTwoTimes() {
        let text = VisitFormat.window("2026-12-18T15:00:00Z", "2026-12-18T17:00:00Z")
        #expect(text.contains("–"))
        #expect(text != "—")
    }
}
