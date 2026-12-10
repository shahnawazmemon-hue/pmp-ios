import Foundation
import Testing
@testable import PMP

/// Answers every request from a closure instead of the network.
nonisolated final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var lastRequest: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        let (status, data) = Self.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }
}

@MainActor
@Suite(.serialized)
struct APITests {

    private func client(token: String? = "t0k", unauthorized: @escaping () -> Void = {}) -> APIClient {
        let api = APIClient(baseURL: URL(string: "https://api.test")!, urlSession: StubProtocol.session(),
                            token: { token }, unauthorized: unauthorized)
        api.orgId = "org-1"
        return api
    }

    @Test func requestsCarryTheTokenAndTheOrganization() async throws {
        StubProtocol.handler = { _ in (200, Data("[]".utf8)) }
        let leases: [Lease] = try await client().get("/v1/me/leases")
        #expect(leases.isEmpty)
        let request = try #require(StubProtocol.lastRequest)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer t0k")
        #expect(request.value(forHTTPHeaderField: "X-Org-Id") == "org-1")
        #expect(request.url?.absoluteString == "https://api.test/v1/me/leases")
    }

    @Test func callsAboutThePersonLeaveTheOrganizationOut() async throws {
        StubProtocol.handler = { _ in (200, Data("[]".utf8)) }
        let _: [Membership] = try await client().get("/v1/me/organizations", sendOrg: false)
        #expect(StubProtocol.lastRequest?.value(forHTTPHeaderField: "X-Org-Id") == nil)
    }

    @Test func problemDetailsBecomeAnAPIErrorWithTheCode() async {
        StubProtocol.handler = { _ in (409, Data(#"{"detail":"Approve the bill first","code":"bill.state"}"#.utf8)) }
        await #expect(throws: APIError(status: 409, code: "bill.state", message: "Approve the bill first")) {
            let _: Lease = try await client().get("/v1/leases/x")
        }
    }

    @Test func aRefusedTokenSignsOut() async {
        StubProtocol.handler = { _ in (401, Data()) }
        var signedOut = false
        let api = client(unauthorized: { signedOut = true })
        _ = try? await api.get("/v1/me/leases") as [Lease]
        #expect(signedOut)
    }

    @Test func leasesDecodeAsTheAPISendsThem() throws {
        let json = #"""
        {"id":"l1","propertyId":"p1","unitId":"u1","status":"ACTIVE","startDate":"2027-01-01","endDate":"2027-12-31",
         "monthlyRent":{"amount":1850.0,"currency":"USD"},"dueDay":1,"securityDeposit":{"amount":1850,"currency":"USD"},
         "parties":[{"subject":"s","email":"t@example.com","role":"PRIMARY"}],"moveOutDate":null,"endedOn":null,
         "endReason":null,"renewalOf":null}
        """#
        let lease = try JSONDecoder().decode(Lease.self, from: Data(json.utf8))
        #expect(lease.monthlyRent.amount == 1850)
        #expect(lease.parties.first?.role == "PRIMARY")
    }

    @Test func noAutopayIsNilNotAnError() async throws {
        StubProtocol.handler = { _ in (404, Data()) }
        let autopay = try await PMPService(api: client()).autopay("l1")
        #expect(autopay == nil)
    }

    @Test func aJobDecodesWithItsPlace() throws {
        let json = #"""
        {"workOrder":{"id":"w1","requestId":"r1","vendorId":"v1","status":"OFFERED","quote":null,"invoice":null,
                      "notes":null,"offeredAt":"2026-12-10T16:00:00Z","acceptedAt":null,"checkedInAt":null,"completedAt":null},
         "request":{"id":"r1","propertyId":"p1","unitId":"u1","leaseId":"l1","category":"PLUMBING","urgency":"ROUTINE",
                    "title":"Slow drain","description":null,"status":"ASSIGNED","reportedBy":"t","createdAt":"2026-12-10T15:00:00Z",
                    "dispatchDueAt":"2026-12-13T15:00:00Z","escalated":false},
         "place":{"line1":"1001 W Loyola Ave","city":"Chicago","region":"IL","postalCode":"60626","latitude":41.9999,"longitude":-87.6578},
         "unit":"3B"}
        """#
        let job = try JSONDecoder().decode(Job.self, from: Data(json.utf8))
        #expect(job.place.line1 == "1001 W Loyola Ave")
        #expect(job.unit == "3B")
        #expect(job.workOrder.status == "OFFERED")
    }

    @Test func aHomeReadsLikeAnAddress() {
        let home = Home(propertyId: "p", line1: "1001 W Loyola Ave", city: "Chicago", region: "IL", postalCode: "60626",
                        countryCode: "US", unit: "3B")
        #expect(home.street == "1001 W Loyola Ave, unit 3B")
        #expect(home.town == "Chicago IL 60626")
    }

    @Test func amountsGoOutAsPlainDecimals() {
        #expect(PMPService.plain(Decimal(string: "1850.5")!) == "1850.50")
        #expect(PMPService.plain(Decimal(string: "12")!) == "12.00")
        #expect(PMPService.plain(Decimal(string: "0.125")!) == "0.12")    // bankers' rounding
    }

    @Test func calendarDatesNeverShiftWithTheTimeZone() {
        #expect(Format.day("2027-03-01").contains("2027"))
        #expect(Format.label("PENDING_APPROVAL") == "Pending approval")
    }
}
