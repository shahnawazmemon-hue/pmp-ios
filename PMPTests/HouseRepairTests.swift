import Foundation
import Testing
@testable import PMP

/// A homeowner's repairs: choosing a pro nearby.
struct HouseRepairTests {

    @Test func aProShowsDistanceRatingAndCredentials() throws {
        let json = """
            {"providerId":"p1","businessName":"Quick Plumbing","trades":["PLUMBING"],"distanceKm":3.24,"rating":4.8,
             "ratingCount":12,"licensed":true,"insured":false,"vendorId":null}
            """
        let pro = try JSONDecoder().decode(HousePro.self, from: Data(json.utf8))
        #expect(pro.vendorId == nil)
        #expect(ProsSection.facts(pro) == "3.2 km · ★ 4.8 (12) · Licensed")
    }

    @Test func aHomeownersOpenRepairAsksThemToChooseAPro() throws {
        let json = """
            {"id":"r1","propertyId":"h1","category":"PLUMBING","urgency":"ROUTINE","title":"Leaking tap","status":"OPEN",
             "reportedBy":"me","escalated":false,"approval":"APPROVED","createdAt":"2026-12-25T16:00:00Z",
             "dispatchDueAt":"2026-12-26T16:00:00Z"}
            """
        let request = try JSONDecoder().decode(ServiceRequest.self, from: Data(json.utf8))
        #expect(RequestsView.progress(request, house: true).hasSuffix("Choose a pro to send it to."))
        #expect(RequestsView.progress(request).contains("A vendor will be sent"))
    }
}
