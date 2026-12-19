import Foundation

/// A time the vendor offered to visit; the tenant picks one.
struct VisitSlot: Codable, Hashable, Identifiable {
    var id: String
    var startsAt: String
    var endsAt: String
    var chosen: Bool
}

/// Where a job stands: the visit window, and while the vendor is on the way, where they are.
struct Tracking: Codable, Hashable {
    var workOrderId: String
    var status: String
    var visitStartsAt: String?
    var visitEndsAt: String?
    var onTheWayAt: String?
    var latitude: Double?
    var longitude: Double?
    var positionAt: String?
    var distanceKm: Double?
    var etaMinutes: Int?
    var arrivedAt: String?
    var propertyLatitude: Double
    var propertyLongitude: Double
    /// The drive time and distance are by road (the routing server); otherwise a straight-line estimate.
    var etaByRoad: Bool?

    /// The vendor is on the way and their phone has said where they are.
    var following: Bool { status == "ACCEPTED" && onTheWayAt != nil && latitude != nil && longitude != nil }
}

struct JobMessage: Codable, Hashable, Identifiable {
    var id: String
    var sender: String
    var role: String            // REPORTER, VENDOR, STAFF
    var body: String
    var createdAt: String
}

struct TimelineEntry: Codable, Hashable {
    var at: String
    var kind: String
    var text: String
}

extension PMPService {
    func slots(_ workOrderId: String) async throws -> [VisitSlot] {
        try await api.get("/v1/work-orders/\(workOrderId)/slots")
    }

    func proposeSlots(_ workOrderId: String, _ times: [(start: Date, end: Date)]) async throws -> [VisitSlot] {
        struct Slot: Encodable { let startsAt: String; let endsAt: String }
        struct Body: Encodable { let slots: [Slot] }
        let iso = ISO8601DateFormatter()
        return try await api.put("/v1/work-orders/\(workOrderId)/slots",
                                 body: Body(slots: times.map { Slot(startsAt: iso.string(from: $0.start), endsAt: iso.string(from: $0.end)) }))
    }

    func chooseSlot(_ workOrderId: String, slotId: String) async throws -> Tracking {
        try await api.post("/v1/work-orders/\(workOrderId)/slots/\(slotId)/choose", body: APIClient.Empty())
    }

    func onTheWay(_ workOrderId: String, latitude: Double, longitude: Double, accuracy: Double?) async throws -> Tracking {
        try await api.post("/v1/work-orders/\(workOrderId)/on-the-way",
                           body: PositionBody(latitude: latitude, longitude: longitude, accuracyMeters: accuracy))
    }

    func reportPosition(_ workOrderId: String, latitude: Double, longitude: Double, accuracy: Double?) async throws -> Tracking {
        try await api.put("/v1/work-orders/\(workOrderId)/position",
                          body: PositionBody(latitude: latitude, longitude: longitude, accuracyMeters: accuracy))
    }

    func tracking(_ workOrderId: String) async throws -> Tracking {
        try await api.get("/v1/work-orders/\(workOrderId)/tracking")
    }

    func messages(_ workOrderId: String) async throws -> [JobMessage] {
        try await api.get("/v1/work-orders/\(workOrderId)/messages")
    }

    func send(_ workOrderId: String, message: String) async throws -> JobMessage {
        struct Body: Encodable { let body: String }
        return try await api.post("/v1/work-orders/\(workOrderId)/messages", body: Body(body: message))
    }

    func timeline(ofRequest requestId: String) async throws -> [TimelineEntry] {
        try await api.get("/v1/service-requests/\(requestId)/timeline")
    }
}

private struct PositionBody: Encodable {
    let latitude: Double
    let longitude: Double
    let accuracyMeters: Double?
}

enum VisitFormat {
    /// "Thu, Dec 18, 2:00 – 4:00 PM"
    static func window(_ start: String?, _ end: String?) -> String {
        guard let s = Format.instant(start), let e = Format.instant(end) else { return "—" }
        let day = s.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let from = s.formatted(date: .omitted, time: .shortened)
        let to = e.formatted(date: .omitted, time: .shortened)
        return "\(day), \(from) – \(to)"
    }

    /// "12 min by road · 8.4 km", or "About 12 min away" from the straight-line estimate.
    static func eta(minutes: Int, km: Double?, byRoad: Bool) -> String {
        let distance = km.map { " · " + $0.formatted(.number.precision(.fractionLength(1))) + " km" } ?? ""
        return byRoad ? "\(minutes) min by road\(distance)" : "About \(minutes) min away\(distance)"
    }
}
