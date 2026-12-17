import Foundation
import Testing
@testable import PMP

/// A manager approves every tenant request; the phone says so.
@MainActor
struct ApprovalTests {

    private func request(status: String, approval: String?, note: String? = nil) throws -> ServiceRequest {
        var fields = #""id":"r1","propertyId":"p1","category":"PLUMBING","urgency":"URGENT","title":"Leak","#
            + #""status":"\#(status)","reportedBy":"tenant1","createdAt":"2026-12-16T10:00:00Z","#
            + #""dispatchDueAt":"2026-12-16T14:00:00Z","escalated":false"#
        if let approval { fields += #","approval":"\#(approval)""# }
        if let note { fields += #","decisionNote":"\#(note)""# }
        return try JSONDecoder().decode(ServiceRequest.self, from: Data("{\(fields)}".utf8))
    }

    @Test func aNewRequestWaitsForTheManager() throws {
        let r = try request(status: "OPEN", approval: "PENDING")
        #expect(r.shownStatus == "WAITING_FOR_APPROVAL")
        #expect(Format.label(r.shownStatus) == "Waiting for approval")
        #expect(RequestsView.progress(r).contains("reviewing"))
    }

    @Test func aTurnedDownRequestSaysWhy() throws {
        let r = try request(status: "CANCELLED", approval: "REJECTED", note: "The lease makes this yours")
        #expect(r.shownStatus == "TURNED_DOWN")
        #expect(r.decisionNote == "The lease makes this yours")
    }

    @Test func approvedAndOlderRequestsShowTheirStatus() throws {
        #expect(try request(status: "ASSIGNED", approval: "APPROVED").shownStatus == "ASSIGNED")
        #expect(try request(status: "OPEN", approval: nil).shownStatus == "OPEN")
    }
}
