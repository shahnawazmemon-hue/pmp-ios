import Foundation
import Testing
@testable import PMP

@MainActor
struct TripSharingTests {
    @Test func aTripTheAppWasClosedDuringIsRememberedUntilStopped() throws {
        let defaults = try #require(UserDefaults(suiteName: "trip-tests-\(UUID().uuidString)"))
        let trip = TripSharing.Trip(orgId: "o1", workOrderId: "w1", startedAt: .now)
        defaults.set(try JSONEncoder().encode(trip), forKey: "pmp.trip")

        let sharing = TripSharing(defaults: defaults)
        #expect(sharing.trip == trip)
        #expect(!sharing.isSharing("w1"))   // remembered, but nothing runs until resumed

        sharing.stop()
        #expect(sharing.trip == nil)
        #expect(defaults.data(forKey: "pmp.trip") == nil)
        #expect(TripSharing(defaults: defaults).trip == nil)
    }

    @Test func driveTimesSayWhetherTheyAreByRoad() {
        #expect(VisitFormat.eta(minutes: 12, km: 8.44, byRoad: true) == "12 min by road · 8.4 km")
        #expect(VisitFormat.eta(minutes: 7, km: nil, byRoad: false) == "About 7 min away")
    }

    @Test func trackingWithoutTheRoadFlagStillDecodes() throws {
        let json = #"{"workOrderId":"w1","status":"ACCEPTED","propertyLatitude":41.9,"propertyLongitude":-87.6,"etaMinutes":9}"#
        let old = try JSONDecoder().decode(Tracking.self, from: Data(json.utf8))
        #expect(old.etaByRoad == nil)
        let road = try JSONDecoder().decode(Tracking.self, from: Data(json.replacingOccurrences(of: "}", with: #","etaByRoad":true}"#).utf8))
        #expect(road.etaByRoad == true)
    }
}
