import CoreLocation
import Foundation
import MapKit

// The public homes search: anyone can use it, signed in or not. None of these calls names an
// organization; a listing belongs to whoever manages it, which the API works out.

struct ListingMedia: Codable, Hashable, Identifiable {
    var documentId: String
    var kind: String               // PHOTO, VIDEO, FLOOR_PLAN
    var caption: String?
    var contentType: String?
    var width: Int?
    var height: Int?
    /// Signed links: they work for half an hour (expiresAt).
    var url: URL?
    var displayUrl: URL?
    var thumbUrl: URL?
    var expiresAt: String?
    var id: String { documentId }
}

struct Listing: Codable, Hashable, Identifiable {
    var id: String                 // the unit's id
    var propertyId: String
    var unitLabel: String
    var line1: String
    var city: String
    var region: String?
    var postalCode: String?
    var countryCode: String
    var latitude: Double
    var longitude: Double
    var type: String?
    var bedrooms: Int?
    var bathrooms: Decimal?
    var areaSqFt: Int?
    var askingRent: Decimal?
    var currency: String?
    var availableFrom: String?
    var description: String?
    var distanceKm: Double?
    var amenities: [String]
    var pets: String
    var smokingAllowed: Bool
    var utilitiesIncluded: [String]
    var media: [ListingMedia]

    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }

    /// "233 S Wacker Dr, 4B"; a house let as a whole is just its street address.
    var title: String { unitLabel == "Main" ? line1 : "\(line1), \(unitLabel)" }

    var place: String { [city, region, postalCode].compactMap { $0 }.joined(separator: ", ") }

    var rent: String {
        guard let askingRent else { return "Ask" }
        return Format.money(askingRent, currency: currency ?? "USD")
    }

    /// "$2,100": short, for a map pin.
    var pinRent: String {
        guard let askingRent else { return "•" }
        return askingRent.formatted(.currency(code: currency ?? "USD").precision(.fractionLength(0)))
    }

    /// "2 bd · 1 ba · 900 sq ft · Apartment"
    var facts: String {
        var parts: [String] = []
        if let bedrooms { parts.append(bedrooms == 0 ? "Studio" : "\(bedrooms) bd") }
        if let bathrooms { parts.append("\(bathrooms.formatted()) ba") }
        if let areaSqFt { parts.append("\(areaSqFt.formatted()) sq ft") }
        if let type { parts.append(Format.label(type)) }
        return parts.joined(separator: " · ")
    }

    var cover: ListingMedia? { media.first { $0.kind == "PHOTO" && $0.thumbUrl != nil } }

    var petsText: String {
        switch pets {
        case "CATS": "Cats allowed"
        case "DOGS": "Dogs allowed"
        case "CATS_AND_DOGS": "Cats and dogs allowed"
        default: "No pets"
        }
    }
}

struct ListingResults: Codable, Hashable {
    var total: Int
    var page: Int
    var size: Int
    var items: [Listing]
}

struct NearbyPlace: Codable, Hashable, Identifiable {
    var name: String
    var category: String           // SCHOOL, GROCERY, TRANSIT, PARK, HEALTH, RESTAURANT
    var kind: String
    var latitude: Double
    var longitude: Double
    var distanceM: Double
    var id: String { "\(category)|\(name)|\(latitude)" }

    static let categories: [(key: String, title: String, symbol: String)] = [
        ("SCHOOL", "Schools", "graduationcap"),
        ("GROCERY", "Groceries", "cart"),
        ("TRANSIT", "Transit", "tram"),
        ("PARK", "Parks", "leaf"),
        ("HEALTH", "Health care", "cross.case"),
        ("RESTAURANT", "Places to eat", "fork.knife"),
    ]

    var distance: String {
        distanceM < 1000 ? "\(Int((distanceM / 10).rounded()) * 10) m" : String(format: "%.1f km", distanceM / 1000)
    }
}

struct Nearby: Codable, Hashable {
    var places: [NearbyPlace]
    var attribution: String
}

/// What the search is narrowed to. Empty fields: anything.
struct ListingFilters: Hashable {
    var text = ""
    var minBedrooms: Int?
    var maxRent: Int?
    var type: String?
    var pets: String?              // "cats" or "dogs"
    var amenities: Set<String> = []
    /// "north,west,south,east": the part of the map searched; nil: everywhere.
    var bbox: String?

    static let amenityChoices = [
        "PARKING", "GARAGE", "EV_CHARGING", "IN_UNIT_LAUNDRY", "SHARED_LAUNDRY", "AIR_CONDITIONING", "HEATING",
        "DISHWASHER", "BALCONY", "YARD", "POOL", "GYM", "ELEVATOR", "WHEELCHAIR_ACCESS", "FURNISHED", "STORAGE",
        "DOORMAN", "BIKE_STORAGE",
    ]
    static let types = ["APARTMENT", "CONDO", "TOWNHOUSE", "SINGLE_FAMILY", "MULTI_FAMILY", "COMMERCIAL"]

    var query: [String: String?] {
        let q = text.trimmingCharacters(in: .whitespaces)
        return [
            "q": q.isEmpty ? nil : q,
            "minBedrooms": minBedrooms.map(String.init),
            "maxRent": maxRent.map(String.init),
            "currency": maxRent == nil ? nil : "USD",
            "types": type,
            "pets": pets,
            "amenities": amenities.isEmpty ? nil : amenities.sorted().joined(separator: ","),
            "bbox": bbox,
            "size": "50",
        ]
    }

    /// How many filters other than the text and the map are set: the Filters button shows it.
    var count: Int {
        [minBedrooms != nil, maxRent != nil, type != nil, pets != nil].filter { $0 }.count + amenities.count
    }

    static func bbox(of region: MKCoordinateRegion) -> String {
        let north = min(90, region.center.latitude + region.span.latitudeDelta / 2)
        let south = max(-90, region.center.latitude - region.span.latitudeDelta / 2)
        let west = max(-180, region.center.longitude - region.span.longitudeDelta / 2)
        let east = min(180, region.center.longitude + region.span.longitudeDelta / 2)
        return [north, west, south, east].map { String(format: "%.5f", $0) }.joined(separator: ",")
    }
}

struct TourRequest: Encodable {
    var name: String
    var email: String
    var phone: String?
    var preferredTimes: String?
    var message: String?
}

struct ApplicationForm: Encodable {
    var unitId: String
    var name: String
    var email: String?
    var phone: String?
    var moveIn: String?
    var occupants: Int?
    var pets: String?
    var monthlyIncome: Decimal?
    var currency: String?
    var employer: String?
    var currentAddress: String?
    var message: String?
}

struct MyApplication: Codable, Hashable, Identifiable {
    var id: String
    var unitId: String
    var listingTitle: String
    var status: String             // SUBMITTED, REVIEWING, APPROVED, DECLINED, WITHDRAWN
    var createdAt: String
    var decidedAt: String?
}

extension PMPService {
    func listings(_ filters: ListingFilters) async throws -> ListingResults {
        try await api.get("/v1/listings", query: filters.query, sendOrg: false)
    }

    func listing(_ unitId: String) async throws -> Listing {
        try await api.get("/v1/listings/\(unitId)", sendOrg: false)
    }

    func nearby(_ unitId: String) async throws -> Nearby {
        try await api.get("/v1/listings/\(unitId)/nearby", sendOrg: false)
    }

    func requestTour(_ unitId: String, _ request: TourRequest) async throws {
        let _: APIClient.Empty? = try await api.post("/v1/listings/\(unitId)/tour-requests", body: request, sendOrg: false)
    }

    /// Signed in: the application is the person's own, whichever organization manages the home.
    func apply(_ form: ApplicationForm) async throws -> MyApplication {
        try await api.post("/v1/me/applications", body: form, sendOrg: false)
    }

    func myApplications() async throws -> [MyApplication] {
        try await api.get("/v1/me/applications", sendOrg: false)
    }

    func withdraw(_ applicationId: String) async throws {
        try await api.delete("/v1/me/applications/\(applicationId)")
    }
}

/// A visitor's question about a home, answered from its listing (no sign-in needed).
struct ListingAnswer: Codable, Hashable {
    var answer: String
    var askLandlord: Bool
}

extension PMPService {
    func askListing(_ unitId: String, question: String, history: [(fromVisitor: Bool, text: String)]) async throws -> ListingAnswer {
        struct Turn: Encodable { let fromVisitor: Bool; let text: String }
        struct Body: Encodable { let question: String; let history: [Turn] }
        return try await api.post("/v1/listings/\(unitId)/questions",
                                  body: Body(question: question, history: history.suffix(6).map { Turn(fromVisitor: $0.fromVisitor, text: $0.text) }),
                                  sendOrg: false)
    }
}
