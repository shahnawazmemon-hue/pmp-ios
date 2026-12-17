import Foundation
import Testing
@testable import PMP

/// The assistant's reading of a repair, as the tenant's phone sees it.
@MainActor
@Suite(.serialized)
struct AssessmentTests {

    private func service() -> PMPService {
        let api = APIClient(baseURL: URL(string: "https://api.test")!, urlSession: StubProtocol.session(),
                            token: { "t0k" }, unauthorized: {})
        api.orgId = "org-1"
        return PMPService(api: api)
    }

    @Test func noAssessmentYetIsNil() async throws {
        StubProtocol.handler = { _ in (404, Data(#"{"status":404}"#.utf8)) }
        #expect(try await service().assessment(ofRequest: "r1") == nil)
    }

    @Test func aDoneAssessmentReadsWithoutTheCost() async throws {
        StubProtocol.handler = { _ in
            (200, Data(#"""
            {"requestId":"r1","status":"DONE","trade":"PLUMBING","urgency":"URGENT",
             "summary":"Water is dripping from the trap under the sink.","safety":["Keep the outlet dry"],
             "tenantAdvice":"Put a bowl under the drip.","confidence":"MEDIUM","mediaCount":3,
             "requestedAt":"2026-12-16T10:00:00Z","finishedAt":"2026-12-16T10:00:09Z"}
            """#.utf8))
        }
        let a = try #require(try await service().assessment(ofRequest: "r1"))
        #expect(a.status == "DONE")
        #expect(a.trade == "PLUMBING")
        #expect(a.safety == ["Keep the outlet dry"])
        #expect(a.tenantAdvice == "Put a bowl under the drip.")
        let request = try #require(StubProtocol.lastRequest)
        #expect(request.url?.path == "/v1/service-requests/r1/assessment")
    }
}
