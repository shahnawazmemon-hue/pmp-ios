import Foundation
import Testing
@testable import PMP

/// An inspection's photos grouped by room, in the order the rooms were first photographed.
@MainActor
struct InspectionTests {

    @Test func photosAreGroupedByRoom() throws {
        let json = #"""
        {"id":"i1","leaseId":"l1","kind":"MOVE_IN","startedAt":"2026-06-01T10:00:00Z","photos":[
          {"documentId":"d1","room":"Kitchen","addedBy":"t","addedAt":"2026-06-01T10:01:00Z"},
          {"documentId":"d2","room":"Bathroom","note":"Crack in the tile","addedBy":"t","addedAt":"2026-06-01T10:02:00Z"},
          {"documentId":"d3","room":"Kitchen","addedBy":"t","addedAt":"2026-06-01T10:03:00Z"}]}
        """#
        let inspection = try JSONDecoder().decode(Inspection.self, from: Data(json.utf8))
        #expect(!inspection.completed)
        #expect(inspection.rooms.map(\.name) == ["Kitchen", "Bathroom"])
        #expect(inspection.rooms.first?.photos.map(\.documentId) == ["d1", "d3"])
        #expect(inspection.rooms.last?.photos.first?.note == "Crack in the tile")
    }
}
