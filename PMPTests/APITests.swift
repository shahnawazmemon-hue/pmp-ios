import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import PMP

/// Answers every request from a closure instead of the network.
nonisolated final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var lastRequest: URLRequest?
    /// Every request since the last reset, in order.
    nonisolated(unsafe) static var requests: [URLRequest] = []
    /// Extra response headers for the next answers (reset by the tests that set them).
    nonisolated(unsafe) static var headers: [String: String] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        Self.requests.append(request)
        let (status, data) = Self.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"].merging(Self.headers) { $1 })!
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

    @Test func aManagerAskedForTwoStepsIsToldSoAndNotSignedOut() async {
        StubProtocol.headers = ["WWW-Authenticate": #"Bearer error="insufficient_user_authentication", error_description="Managers sign in with two steps", acr_values="mfa""#]
        defer { StubProtocol.headers = [:] }
        StubProtocol.handler = { _ in
            (401, Data(#"{"detail":"Managers sign in with two steps: your password and a code from an authenticator app.","code":"auth.two-step"}"#.utf8))
        }
        var signedOut = false
        var asked = false
        let api = APIClient(baseURL: URL(string: "https://api.test")!, urlSession: StubProtocol.session(),
                            token: { "t0k" }, unauthorized: { signedOut = true }, twoStepRequired: { asked = true })
        api.orgId = "org-1"
        do {
            let _: [Lease] = try await api.scoped(to: "org-2").get("/v1/leases")
            Issue.record("expected an error")
        } catch let error as APIError {
            #expect(error.needsTwoStep)
            #expect(!error.needsRecentSignIn)
        } catch {
            Issue.record("unexpected \(error)")
        }
        #expect(asked)          // also from a client scoped to another organization
        #expect(!signedOut)
    }

    @Test func twoStepsAskKeycloakForAnAuthenticatorCode() throws {
        let oidc = OIDCClient(config: AppConfig(apiBaseURL: URL(string: "https://api.test")!,
                                                issuer: URL(string: "https://kc.test/realms/pmp")!, clientID: "pmp-ios",
                                                redirectURI: URL(string: "com.pmp.app:/oauth2redirect")!, testPayments: false))
        let endpoints = OIDCClient.Endpoints(authorization_endpoint: URL(string: "https://kc.test/auth")!,
                                             token_endpoint: URL(string: "https://kc.test/token")!,
                                             end_session_endpoint: nil)
        let request = oidc.authorizationRequest(endpoints, prompt: "login", acrValues: "mfa")
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains(URLQueryItem(name: "acr_values", value: "mfa")))
        #expect(items.contains(URLQueryItem(name: "prompt", value: "login")))
    }

    @Test func anActionNeedingARecentSignInAsksForOneInsteadOfSigningOut() async {
        StubProtocol.headers = ["WWW-Authenticate": #"Bearer error="insufficient_user_authentication", max_age=300"#]
        defer { StubProtocol.headers = [:] }
        StubProtocol.handler = { _ in
            (401, Data(#"{"detail":"For your security, sign in again to pay.","code":"auth.recent-sign-in"}"#.utf8))
        }
        var signedOut = false
        let api = client(unauthorized: { signedOut = true })
        do {
            let _: Lease = try await api.post("/v1/leases/l1/payments", body: APIClient.Empty())
            Issue.record("expected an error")
        } catch let error as APIError {
            #expect(error.needsRecentSignIn)
            #expect(error.message == "For your security, sign in again to pay.")
        } catch {
            Issue.record("unexpected \(error)")
        }
        #expect(!signedOut)
    }

    @Test func signingInAgainAsksForThePassword() throws {
        let config = AppConfig(apiBaseURL: URL(string: "https://api.test")!, issuer: URL(string: "https://kc.test/realms/pmp")!,
                               clientID: "pmp-ios", redirectURI: URL(string: "com.pmp.app:/oauth2redirect")!,
                               testPayments: false)
        let endpoints = OIDCClient.Endpoints(authorization_endpoint: URL(string: "https://kc.test/auth")!,
                                             token_endpoint: URL(string: "https://kc.test/token")!, end_session_endpoint: nil)
        let request = OIDCClient(config: config).authorizationRequest(endpoints, prompt: "login", loginHint: "t@example.com")
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.first { $0.name == "prompt" }?.value == "login")
        #expect(items.first { $0.name == "login_hint" }?.value == "t@example.com")
        let plain = OIDCClient(config: config).authorizationRequest(endpoints)
        #expect(!(plain.url.query() ?? "").contains("prompt"))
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

    // ---- photos and ratings ----

    @Test func theHomePageDecodesEverySectionAndAskWithoutAnOrganizationWhenThereIsNone() async throws {
        StubProtocol.requests = []
        StubProtocol.handler = { _ in
            (200, Data(#"""
            {"organization":{"id":"o1","name":"Lakeview","role":"MANAGER"},"roles":["STAFF","TENANT","PROVIDER"],
             "staff":{"canApprove":true,"units":12,"occupied":10,"onNotice":1,"vacant":1,"occupancyPercent":91.67,
               "monthlyRent":{"USD":18000.00},"owed":{"USD":1500.00},"leasesOwing":1,"openRepairs":3,"emergencies":1,
               "repairsAwaiting":1,"repairsToApprove":[{"kind":"REPAIR","id":"r1","title":"Leak","detail":"12 Home St, Chicago",
               "date":"2026-12-17","status":"EMERGENCY"}],"billsAwaiting":0,"billsToApprove":[],"leasesEnding":2,
               "endingSoon":[],"warnings":0,"topWarnings":[]},
             "tenant":{"homes":[{"leaseId":"l1","unit":"1A","owed":{"amount":1500.00,"currency":"USD"},"autopay":true,
               "nextCharge":{"kind":"CHARGE","id":"c1","title":"RENT","amount":{"amount":1500.00,"currency":"USD"},
               "date":"2027-01-01","status":"DUE"},"leaseEnds":"2027-06-30"}],"openRequests":[]},
             "provider":{"id":"p1","businessName":"Northern Pipes","status":"VERIFIED","available":true,"offered":2,
               "activeJobs":[],"jobsDoneThisYear":9,"receivedThisYear":{"USD":1800.00},"feesThisYear":{"USD":200.00},
               "onTheWay":{},"licenceExpires":"2030-12-31"},
             "unavailable":[]}
            """#.utf8))
        }
        let home = try await PMPService(api: client()).home(inOrganization: false)
        #expect(home.roles == ["STAFF", "TENANT", "PROVIDER"])
        #expect(home.staff?.repairsToApprove.first?.status == "EMERGENCY")
        #expect(home.staff?.owed["USD"] == Decimal(string: "1500"))
        #expect(home.tenant?.homes.first?.nextCharge?.amount?.amount == Decimal(string: "1500"))
        #expect(home.provider?.receivedThisYear["USD"] == Decimal(string: "1800"))
        #expect(home.owner == nil)
        let request = try #require(StubProtocol.requests.first)
        #expect(request.url?.path() == "/v1/home")
        #expect(request.value(forHTTPHeaderField: "X-Org-Id") == nil)
        #expect(Format.money(byCurrency: [:]) == "None")
    }

    @Test func earningsComeFromTheMarketplaceForTheYear() async throws {
        StubProtocol.requests = []
        StubProtocol.handler = { _ in
            (200, Data(#"""
            [{"year":2026,"currency":"USD","jobsPaid":2,"invoiced":400.00,"fees":40.00,"received":360.00,
              "jobsWaiting":1,"waiting":90.00}]
            """#.utf8))
        }
        let year = try await PMPService(api: client()).marketplaceEarnings(year: 2026)
        #expect(year.first?.received == Decimal(string: "360"))
        #expect(year.first?.jobsWaiting == 1)
        let request = try #require(StubProtocol.requests.first)
        #expect(request.url?.path() == "/v1/marketplace/me/earnings")
        #expect(request.url?.query()?.contains("year=2026") == true)
        #expect(request.value(forHTTPHeaderField: "X-Org-Id") == nil)
    }

    @Test func aCertificateGoesToTheMarketplaceWithoutAnOrganization() async throws {
        StubProtocol.requests = []
        StubProtocol.handler = { request in
            switch (request.httpMethod ?? "", request.url?.path() ?? "") {
            case ("POST", "/v1/marketplace/me/certificates/uploads"):
                return (201, Data(#"""
                {"documentId":"c1","uploadUrl":"https://files.test/pmp-documents/m/c1?X-Amz-Signature=abc",
                 "headers":{"Content-Type":"application/pdf"},"expiresAt":"2027-03-01T17:30:00Z"}
                """#.utf8))
            case ("PUT", _):
                return (200, Data())
            default:
                return (200, Data(#"""
                {"documentId":"c1","kind":"LICENSE","fileName":"licence.pdf","contentType":"application/pdf",
                 "status":"PROCESSING","addedAt":"2027-03-01T17:00:00Z"}
                """#.utf8))
            }
        }
        let cert = try await PMPService(api: client()).uploadCertificate(Data([1, 2, 3]), kind: "LICENSE",
                                                                         contentType: "application/pdf", name: "licence.pdf")
        #expect(cert.kind == "LICENSE")
        let seen = StubProtocol.requests
        #expect(seen.map { $0.httpMethod ?? "" } == ["POST", "PUT", "POST"])
        #expect(seen[0].value(forHTTPHeaderField: "X-Org-Id") == nil)
        #expect(seen[2].url?.path() == "/v1/marketplace/me/certificates/c1/complete")
    }

    @Test func aPhotoGoesStraightToStorageWithoutTheToken() async throws {
        StubProtocol.requests = []
        StubProtocol.handler = { request in
            switch (request.httpMethod ?? "", request.url?.path() ?? "") {
            case ("POST", "/v1/documents/uploads"):
                return (201, Data(#"""
                {"documentId":"d1","uploadUrl":"https://files.test/pmp-documents/o1/d1?X-Amz-Signature=abc",
                 "headers":{"Content-Type":"image/jpeg"},"expiresAt":"2027-03-01T17:30:00Z"}
                """#.utf8))
            case ("PUT", _):
                return (200, Data())
            default:
                return (200, Data(#"""
                {"id":"d1","ownerType":"SERVICE_REQUEST","ownerId":"r1","kind":"PHOTO","fileName":"p.jpg",
                 "contentType":"image/jpeg","sizeBytes":3,"status":"PROCESSING","uploadedBy":"t","createdAt":"2027-03-01T17:00:00Z",
                 "availableAt":"2027-03-01T17:00:05Z"}
                """#.utf8))
            }
        }
        let photo = try await PMPService(api: client()).addPhoto(Data([1, 2, 3]), toRequest: "r1", name: "p.jpg")
        #expect(photo.status == "PROCESSING")      // scanned for malware next, then available
        #expect(!photo.isReady)
        let seen = StubProtocol.requests
        #expect(seen.map { $0.httpMethod ?? "" } == ["POST", "PUT", "POST"])
        let put = seen[1]
        #expect(put.url?.host() == "files.test")
        #expect(put.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(put.value(forHTTPHeaderField: "X-Org-Id") == nil)
        #expect(put.value(forHTTPHeaderField: "Content-Type") == "image/jpeg")
        #expect(seen[2].url?.path() == "/v1/documents/d1/complete")
    }

    @Test func photosBeingCheckedAreListedAndThumbnailsAskedFor() async throws {
        StubProtocol.handler = { request in
            if request.url?.path() == "/v1/documents" {
                return (200, Data(#"""
                [{"id":"a","ownerType":"SERVICE_REQUEST","ownerId":"r1","kind":"PHOTO","fileName":"a.jpg","contentType":"image/jpeg",
                  "sizeBytes":9,"status":"AVAILABLE","createdAt":"2027-03-01T17:00:00Z","renditions":["thumb","display"]},
                 {"id":"b","ownerType":"SERVICE_REQUEST","ownerId":"r1","kind":"PHOTO","fileName":"b.jpg","contentType":"image/jpeg",
                  "sizeBytes":9,"status":"PROCESSING","createdAt":"2027-03-01T17:01:00Z","renditions":[]},
                 {"id":"c","ownerType":"SERVICE_REQUEST","ownerId":"r1","kind":"INVOICE","fileName":"c.pdf","contentType":"application/pdf",
                  "sizeBytes":9,"status":"AVAILABLE","createdAt":"2027-03-01T17:02:00Z"}]
                """#.utf8))
            }
            return (200, Data(#"{"url":"https://files.test/a.thumb.jpg","expiresAt":"2027-03-01T17:05:00Z"}"#.utf8))
        }
        let service = PMPService(api: client())
        let photos = try await service.photos(ofRequest: "r1")
        #expect(photos.map(\.id) == ["a", "b"])
        #expect(photos.map(\.isReady) == [true, false])

        _ = try await service.downloadLink("a", rendition: .thumb)
        #expect(StubProtocol.lastRequest?.url?.absoluteString == "https://api.test/v1/documents/a/download?rendition=thumb")
        _ = try await service.downloadLink("a")
        #expect(StubProtocol.lastRequest?.url?.absoluteString == "https://api.test/v1/documents/a/download")
    }

    @Test func anUnratedJobIsNilNotAnError() async throws {
        StubProtocol.handler = { _ in (404, Data()) }
        let rating = try await PMPService(api: client()).rating("w1")
        #expect(rating == nil)
    }

    @Test func aBlankCommentIsLeftOut() async throws {
        StubProtocol.handler = { _ in
            (201, Data(#"{"workOrderId":"w1","vendorId":"v1","stars":5,"comment":null,"ratedBy":"t","ratedAt":"2027-03-02T09:00:00Z"}"#.utf8))
        }
        _ = try await PMPService(api: client()).rate("w1", stars: 5, comment: "  ")
        let body = try #require(StubProtocol.lastRequest?.httpBodyStream.map(Self.read))
        let sent = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        #expect(sent?["stars"] as? Int == 5)
        #expect(sent?["comment"] == nil)
    }

    @Test func photosLoseTheirLocationAndShrink() throws {
        let original = UIGraphicsImageRenderer(size: CGSize(width: 4000, height: 3000)).jpegData(withCompressionQuality: 0.9) { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4000, height: 3000))
        }
        // Add a GPS position, as a camera would
        let source = try #require(CGImageSourceCreateWithData(original as CFData, nil))
        let tagged = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(tagged, UTType.jpeg.identifier as CFString, 1, nil))
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 41.8789, kCGImagePropertyGPSLatitudeRef: "N",
                                    kCGImagePropertyGPSLongitude: 87.6359, kCGImagePropertyGPSLongitudeRef: "W"]
        CGImageDestinationAddImageFromSource(destination, source, 0, [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        #expect(Self.properties(tagged as Data)[kCGImagePropertyGPSDictionary] != nil)

        let sent = try #require(PhotoPrep.jpeg(from: tagged as Data))
        let properties = Self.properties(sent)
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 2048)
        #expect(properties[kCGImagePropertyPixelHeight] as? Int == 1536)
    }

    // ---- payment methods ----

    @Test func theSetupIntentIsTheClientSecretsFirstPart() {
        #expect(StripeSetup.setupIntentId(fromClientSecret: "seti_1Abc_secret_XyZ") == "seti_1Abc")
    }

    @Test func settingUpAMethodAsksTheAPIAndDecodesStripesAnswer() async throws {
        StubProtocol.handler = { _ in
            (200, Data(#"{"provider":"stripe","clientSecret":"seti_1_secret_x","publishableKey":"pk_test_1","url":null,"account":null}"#.utf8))
        }
        let setup = try await PMPService(api: client()).setupPaymentMethod(type: "ACH", receive: false)
        #expect(setup.provider == "stripe")
        #expect(setup.clientSecret == "seti_1_secret_x")
        let request = try #require(StubProtocol.lastRequest)
        #expect(request.url?.absoluteString == "https://api.test/v1/me/payment-methods/setup")
        let body = try #require(request.httpBodyStream.map(Self.read))
        let sent = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(sent["type"] as? String == "ACH")
        #expect(sent["receive"] as? Bool == false)
    }

    // ---- push notifications ----

    @Test func deviceTokensAreLowercaseHex() {
        #expect(Push.hex(Data([0x00, 0x0f, 0xab, 0xFF])) == "000fabff")
    }

    @Test func notificationLinksOpenTheExactThing() {
        #expect(Push.route(for: "/work-orders/7f3a") == .job("7f3a"))
        #expect(Push.route(for: "/service-requests/1b2c") == .request("1b2c"))
        #expect(Push.route(for: "/leases/9d/balance") == .lease("9d"))
        #expect(Push.route(for: "/marketplace/me") == .marketplace)
        #expect(Push.route(for: "/my-properties") == .ownerAccount)
        #expect(Push.tab(for: "/marketplace/me") == .jobs)
        #expect(Push.route(for: "/marketplace/providers") == nil)
        #expect(Push.route(for: "/leases/9d/charges") == .lease("9d"))
        #expect(Push.route(for: "/leases") == nil)
        #expect(Push.route(for: "/reports/rent-roll") == nil)
        #expect(Push.route(for: "/homes/screenings/s1") == .screening("s1"))
        #expect(Push.tab(for: "/homes/screenings/s1") == .today)
        #expect(Push.route(for: "/homes/screenings") == nil)
    }

    @Test func messagesAreTranslatedIntoMyLanguage() async throws {
        StubProtocol.requests = []
        StubProtocol.handler = { request in
            request.url?.path == "/v1/me/language"
                ? (200, Data(#"{"language":"es"}"#.utf8))
                : (200, Data(#"{"text":"El plomero llega el martes.","from":"en","to":"es"}"#.utf8))
        }
        let service = PMPService(api: client())
        let profile = try await service.setLanguage("es")
        #expect(profile.language == "es")
        let t = try await service.translate("The plumber comes on Tuesday.")
        #expect(t.text == "El plomero llega el martes.")
        #expect(t.to == "es")
        #expect(StubProtocol.requests.first?.value(forHTTPHeaderField: "X-Org-Id") == nil)
    }

    @Test func aHomeownersPageIsAboutTheirHouse() async throws {
        StubProtocol.requests = []
        StubProtocol.handler = { request in
            request.url?.path == "/v1/house/costs/c1/paid"
                ? (200, Data(#"{"id":"c1","category":"ELECTRICITY","payee":"City Power","amount":{"amount":128.40,"currency":"USD"},"billDate":"2026-12-10","paidOn":"2026-12-21","source":"TYPED"}"#.utf8))
                : (200, Data(#"""
                {"organization":{"id":"h1","name":"My home","role":"ADMIN","kind":"HOUSEHOLD"},"roles":["HOMEOWNER"],
                 "homeowner":{"houseId":"p1","address":"12 Elm St, Springfield","currency":"USD","thisMonth":128.40,
                   "thisYear":12063.40,"utilitiesThisYear":128.40,"unpaid":1,
                   "dueSoon":[{"kind":"HOUSE_COST","id":"c1","title":"City Power","detail":"ELECTRICITY",
                     "amount":{"amount":128.40,"currency":"USD"},"date":"2026-12-26","status":"UNPAID"}],
                   "openRepairs":0,"toApprove":[]},
                 "unavailable":[]}
                """#.utf8))
        }
        let service = PMPService(api: client())
        let home = try await service.home(inOrganization: true)
        #expect(home.roles == ["HOMEOWNER"])
        #expect(home.organization?.kind == "HOUSEHOLD")
        #expect(home.homeowner?.thisYear == Decimal(string: "12063.40"))
        #expect(home.homeowner?.dueSoon.first?.kind == "HOUSE_COST")
        let paid = try await service.markPaid("c1")
        #expect(!paid.unpaid)
        #expect(HouseCost.label("SEWER_TRASH") == "Sewer and trash")
        let membership = try JSONDecoder().decode(Membership.self, from: Data(#"{"orgId":"h1","orgName":"My home","role":"ADMIN","kind":"HOUSEHOLD"}"#.utf8))
        #expect(membership.household)
    }

    @Test func anApplicantAgreesToAScreeningOutsideAnyOrganization() async throws {
        StubProtocol.requests = []
        StubProtocol.handler = { _ in
            (200, Data(#"""
            {"id":"s1","listingTitle":"12 Elm St","checks":["CREDIT","EVICTION"],"fee":{"amount":40.00,"currency":"USD"},
             "status":"PAID","requestedAt":"2026-12-20T10:00:00Z","expiresAt":"2027-01-03T10:00:00Z",
             "consentedAt":"2026-12-20T10:05:00Z",
             "disclosure":{"version":"2026-12","provider":"test","providerContact":"Sample","text":"A consumer report."}}
            """#.utf8))
        }
        var form = ConsentForm()
        form.agree = true
        form.ssn = "123-45-6789"
        form.providerToken = "fake_tok_visa"
        let s = try await PMPService(api: client()).consent("s1", form: form, idempotencyKey: "k1")
        #expect(s.status == "PAID")
        #expect(!s.waitingForMe)
        #expect(s.fee.amount == Decimal(40))
        let request = try #require(StubProtocol.requests.first)
        #expect(request.url?.path() == "/v1/me/screenings/s1/consent")
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == "k1")
        #expect(request.value(forHTTPHeaderField: "X-Org-Id") == nil)
    }

    @Test func theInboxCountsAndMarksRead() async throws {
        StubProtocol.handler = { request in
            request.url?.path == "/v1/me/notifications/unread" ? (200, Data(#"{"unread":3}"#.utf8)) : (200, Data(#"{"unread":1}"#.utf8))
        }
        let service = PMPService(api: client())
        #expect(try await service.unreadCount() == 3)
        #expect(try await service.markAllRead(link: "/work-orders/7f3a") == 1)
        let request = try #require(StubProtocol.lastRequest)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://api.test/v1/me/notifications/read")
        let body = try #require(request.httpBodyStream.map(Self.read))
        #expect(try JSONSerialization.jsonObject(with: body) as? [String: String] == ["link": "/work-orders/7f3a"])
    }

    @Test func inboxMessagesDecode() async throws {
        StubProtocol.handler = { _ in
            (200, Data(#"[{"id":"n1","messageClass":"EMERGENCY","channel":"IN_APP","title":"Emergency: Burst pipe","body":null,"link":"/service-requests/r1","status":"SENT","sendAt":"2027-03-02T09:00:00Z","sentAt":"2027-03-02T09:00:00Z","readAt":null}]"#.utf8))
        }
        let inbox = try await PMPService(api: client()).inbox()
        #expect(inbox.count == 1)
        #expect(inbox[0].isUnread)
        #expect(Push.route(for: inbox[0].link) == .request("r1"))
    }

    @Test func notificationLinksOpenTheirTab() {
        #expect(Push.tab(for: "/work-orders/7f3a") == .jobs)
        #expect(Push.tab(for: "/service-requests/1b2c") == .repairs)
        #expect(Push.tab(for: "/leases/9d/balance") == .home)
        #expect(Push.tab(for: "https://192.168.68.63/leases/9d") == .home)
        #expect(Push.tab(for: "/somewhere-else") == nil)
        #expect(Push.tab(for: nil) == nil)
    }

    @Test func registeringThisPhoneSendsTheTokenAndEnvironment() async throws {
        StubProtocol.handler = { _ in (204, Data()) }
        try await PMPService(api: client()).registerDevice(token: "abcd", environment: "sandbox", bundleId: "com.pmp.app")
        let request = try #require(StubProtocol.lastRequest)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.absoluteString == "https://api.test/v1/me/devices")
        let body = try #require(request.httpBodyStream.map(Self.read))
        let sent = try JSONSerialization.jsonObject(with: body) as? [String: String]
        #expect(sent == ["token": "abcd", "environment": "sandbox", "bundleId": "com.pmp.app"])
    }

    @Test func signingOutOfThisPhoneDeletesIt() async throws {
        StubProtocol.handler = { _ in (204, Data()) }
        try await PMPService(api: client()).unregisterDevice(token: "abcd")
        #expect(StubProtocol.lastRequest?.httpMethod == "DELETE")
        #expect(StubProtocol.lastRequest?.url?.absoluteString == "https://api.test/v1/me/devices/abcd")
    }

    private static func properties(_ data: Data) -> [CFString: Any] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return [:] }
        return properties
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

