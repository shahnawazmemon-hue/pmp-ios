import Foundation
import Testing
@testable import PMP

/// A tenant's bill explained and their home's guide, as the server sends them.
struct HomeGuideTests {

    @Test func aFirstBillHasNoMonthBefore() throws {
        let json = """
            {"month":"2026-06","currency":"USD","lines":[],"total":2450.00,"stillOwed":0,"previousTotal":null,"change":null,
             "reasons":["This is the first bill on the lease: $2,450.00."],"answer":"This is your first bill.","askManager":false}
            """
        let bill = try JSONDecoder().decode(BillExplanation.self, from: Data(json.utf8))
        #expect(bill.previousMonth == nil)
        #expect(bill.total == 2450)
        #expect(bill.model == nil)
    }

    @Test func aGuideKeepsItsSectionsInOrder() throws {
        let json = """
            {"id":"g1","propertyId":"p1","sections":[{"heading":"Hot water","text":"In the closet."},{"heading":"Trash","text":"Tuesday."}],
             "published":true,"updatedAt":"2026-12-25T10:00:00Z"}
            """
        let guide = try JSONDecoder().decode(HomeGuide.self, from: Data(json.utf8))
        #expect(guide.sections.map(\.heading) == ["Hot water", "Trash"])
    }
}
