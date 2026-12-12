import Foundation
import MapKit
import Testing
@testable import PMP

/// The public homes search: no organization on any call, filters as the API reads them.
@MainActor
@Suite(.serialized)
struct SearchTests {

    private func service(token: String? = nil) -> PMPService {
        let api = APIClient(baseURL: URL(string: "https://api.test")!, urlSession: StubProtocol.session(),
                            token: { token }, unauthorized: {})
        api.orgId = "org-1"     // a tenant's organization: listings must not carry it
        return PMPService(api: api)
    }

    private static let listing = #"""
    {"id":"u1","propertyId":"p1","unitLabel":"4B","line1":"233 S Wacker Dr","city":"Chicago","region":"IL",
     "postalCode":"60606","countryCode":"US","latitude":41.8789,"longitude":-87.6359,"type":"APARTMENT","bedrooms":2,
     "bathrooms":1.5,"areaSqFt":900,"askingRent":2100,"currency":"USD","availableFrom":"2027-03-01","listed":true,
     "amenities":["PARKING","DISHWASHER"],"pets":"CATS","smokingAllowed":false,"utilitiesIncluded":["WATER"],
     "media":[{"documentId":"d1","kind":"PHOTO","caption":"Living room","thumbUrl":"https://files.test/d1-thumb",
               "displayUrl":"https://files.test/d1"},
              {"documentId":"d2","kind":"VIDEO","url":"https://files.test/d2.mp4"}]}
    """#

    @Test func searchSendsTheFiltersAndNoOrganization() async throws {
        StubProtocol.handler = { _ in (200, Data(#"{"total":1,"page":0,"size":50,"items":[\#(Self.listing)]}"#.utf8)) }
        var filters = ListingFilters()
        filters.text = " Chicago "
        filters.minBedrooms = 2
        filters.maxRent = 2500
        filters.pets = "cats"
        filters.amenities = ["PARKING", "DISHWASHER"]
        let results = try await service(token: "t0k").listings(filters)

        let request = try #require(StubProtocol.lastRequest)
        #expect(request.value(forHTTPHeaderField: "X-Org-Id") == nil)
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        #expect(query == ["q": "Chicago", "minBedrooms": "2", "maxRent": "2500", "currency": "USD", "pets": "cats",
                          "amenities": "DISHWASHER,PARKING", "size": "50"])
        #expect(filters.count == 5)

        let home = try #require(results.items.first)
        #expect(home.title == "233 S Wacker Dr, 4B")
        #expect(home.facts == "2 bd · 1.5 ba · 900 sq ft · Apartment")
        #expect(home.petsText == "Cats allowed")
        #expect(home.cover?.thumbUrl == URL(string: "https://files.test/d1-thumb"))
        #expect(home.media.last?.kind == "VIDEO")
    }

    @Test func theMapsAreaIsNorthWestSouthEast() {
        let region = MKCoordinateRegion(center: .init(latitude: 41.88, longitude: -87.63),
                                        span: .init(latitudeDelta: 0.2, longitudeDelta: 0.4))
        #expect(ListingFilters.bbox(of: region) == "41.98000,-87.83000,41.78000,-87.43000")
    }

    @Test func aTourRequestNeedsNoAccountAndNoOrganization() async throws {
        StubProtocol.handler = { _ in (202, Data(#"{"received":true}"#.utf8)) }
        try await service().requestTour("u1", TourRequest(name: "Ana Lima", email: "ana@example.com", phone: nil,
                                                          preferredTimes: "Saturday", message: nil))
        let request = try #require(StubProtocol.lastRequest)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/v1/listings/u1/tour-requests")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "X-Org-Id") == nil)
    }

    @Test func anApplicationIsThePersonsOwn() async throws {
        StubProtocol.handler = { _ in
            (201, Data(#"{"id":"a1","unitId":"u1","listingTitle":"233 S Wacker Dr, 4B, Chicago","status":"SUBMITTED","createdAt":"2027-02-01T10:00:00Z"}"#.utf8))
        }
        let sent = try await service(token: "t0k").apply(ApplicationForm(unitId: "u1", name: "Ana Lima", monthlyIncome: 7000, currency: "USD"))
        #expect(sent.status == "SUBMITTED")
        let request = try #require(StubProtocol.lastRequest)
        #expect(request.url?.path == "/v1/me/applications")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer t0k")
        #expect(request.value(forHTTPHeaderField: "X-Org-Id") == nil)
    }

    @Test func nearbyPlacesShowShortDistances() {
        let near = NearbyPlace(name: "Lincoln Elementary", category: "SCHOOL", kind: "school", latitude: 0, longitude: 0, distanceM: 447)
        let far = NearbyPlace(name: "Mariano's", category: "GROCERY", kind: "supermarket", latitude: 0, longitude: 0, distanceM: 1234)
        #expect(near.distance == "450 m")
        #expect(far.distance == "1.2 km")
    }
}
