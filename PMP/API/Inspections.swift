import Foundation

/// Photos of each room at move-in and move-out. The photos are documents on the lease; an inspection
/// says which room each shows. Fixed once completed.
struct Inspection: Codable, Hashable, Identifiable {
    struct Photo: Codable, Hashable {
        var documentId: String
        var room: String
        var note: String?
        var addedBy: String
        var addedAt: String
    }

    var id: String
    var leaseId: String
    var kind: String               // MOVE_IN, MOVE_OUT
    var startedAt: String
    var completedAt: String?
    var photos: [Photo]

    var completed: Bool { completedAt != nil }

    /// Rooms in the order first photographed, each with its photos.
    var rooms: [(name: String, photos: [Photo])] {
        var order: [String] = []
        var byRoom: [String: [Photo]] = [:]
        for p in photos {
            if byRoom[p.room] == nil { order.append(p.room) }
            byRoom[p.room, default: []].append(p)
        }
        return order.map { ($0, byRoom[$0] ?? []) }
    }
}

extension PMPService {
    func inspections(leaseId: String) async throws -> [Inspection] {
        try await api.get("/v1/leases/\(leaseId)/inspections")
    }

    /// The photo goes onto the lease, then into the inspection under its room.
    @discardableResult
    func addInspectionPhoto(_ jpeg: Data, leaseId: String, kind: String, room: String, note: String?) async throws -> Inspection {
        struct Upload: Encodable {
            let ownerType = "LEASE"
            let ownerId: String
            let kind = "PHOTO"
            let fileName: String
            let contentType = "image/jpeg"
            let sizeBytes: Int
        }
        struct Add: Encodable { let documentId: String; let room: String; let note: String? }
        let ticket: UploadTicket = try await api.post("/v1/documents/uploads", body: Upload(
            ownerId: leaseId, fileName: "\(room.lowercased().replacingOccurrences(of: " ", with: "-"))-\(Int(Date().timeIntervalSince1970)).jpg",
            sizeBytes: jpeg.count))
        try await api.upload(jpeg, to: ticket.uploadUrl, headers: ticket.headers)
        let _: Document = try await api.post("/v1/documents/\(ticket.documentId)/complete", body: APIClient.Empty())
        return try await api.post("/v1/leases/\(leaseId)/inspections/\(kind)/photos",
                                  body: Add(documentId: ticket.documentId, room: room, note: note))
    }

    func removeInspectionPhoto(leaseId: String, kind: String, documentId: String) async throws {
        try await api.delete("/v1/leases/\(leaseId)/inspections/\(kind)/photos/\(documentId)")
    }

    func completeInspection(leaseId: String, kind: String) async throws -> Inspection {
        try await api.post("/v1/leases/\(leaseId)/inspections/\(kind)/complete", body: APIClient.Empty())
    }
}
