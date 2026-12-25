import Foundation

/// What an invoice says, read by the assistant: empty where it could not tell; notes say what to check.
struct InvoiceDraft: Codable, Hashable {
    struct Line: Codable, Hashable {
        var description: String
        var amount: Decimal?
    }

    var supplier: String?
    var invoiceNumber: String?
    var invoiceDate: String?
    var total: Money?
    var tax: Money?
    var lines: [Line]
    var notes: [String]
    var model: String
}

struct VoiceDraft: Codable, Hashable {
    var transcript: String
    var title: String
    var description: String
    var trade: String
    var urgency: String
}

extension PMPService {
    /// Whether an assistant is set up; false when it cannot be asked.
    func assistantEnabled() async -> Bool {
        struct Status: Decodable { let enabled: Bool }
        return (try? await api.get("/v1/assistant") as Status)?.enabled ?? false
    }

    /// Whether it can also hear (a speech server is set up); older servers don't say, so no.
    func voiceEnabled() async -> Bool {
        struct Status: Decodable { let voice: Bool? }
        return (try? await api.get("/v1/assistant") as Status)?.voice ?? false
    }

    /// What was said and a repair request filled in from it, to check and send. The recording isn't kept.
    func voiceRepair(_ audio: Data, leaseId: String?, propertyId: String?) async throws -> VoiceDraft {
        try await api.postFile("/v1/assistant/voice-repair", query: ["leaseId": leaseId, "propertyId": propertyId],
                               part: "audio", fileName: "note.m4a", contentType: "audio/mp4", data: audio)
    }

    /// The invoice (a photo as JPEG, or a PDF) goes onto the job, is checked for malware, then read.
    /// Nothing is saved from the reading: it fills the amount, and the vendor checks it.
    func readInvoice(_ data: Data, contentType: String, name: String, workOrderId: String,
                     wait: Duration = .seconds(2)) async throws -> InvoiceDraft {
        struct Upload: Encodable {
            let ownerType = "WORK_ORDER"
            let ownerId: String
            let kind = "INVOICE"
            let fileName: String
            let contentType: String
            let sizeBytes: Int
        }
        let ticket: UploadTicket = try await api.post("/v1/documents/uploads", body: Upload(
            ownerId: workOrderId, fileName: name, contentType: contentType, sizeBytes: data.count))
        try await api.upload(data, to: ticket.uploadUrl, headers: ticket.headers)
        var doc: Document = try await api.post("/v1/documents/\(ticket.documentId)/complete", body: APIClient.Empty())
        for _ in 0..<30 where doc.status == "PROCESSING" {
            try await Task.sleep(for: wait)
            let all: [Document] = try await api.get("/v1/documents", query: ["ownerType": "WORK_ORDER", "ownerId": workOrderId])
            doc = all.first { $0.id == doc.id } ?? doc
        }
        guard doc.status == "AVAILABLE" else {
            throw APIError(status: 422, code: "document.unchecked", message: "The invoice could not be checked; try again")
        }
        struct Read: Encodable { let documentId: String; let currency: String? }
        return try await api.post("/v1/assistant/read-invoice", body: Read(documentId: doc.id, currency: nil))
    }
}

/// An answer about the tenant's home, from their lease: `quotes` are the lease's own words.
struct HomeAnswer: Codable, Hashable {
    var answer: String
    var quotes: [String]
    var fromLease: Bool
    var leaseAttached: Bool
    var suggest: String          // NONE, ASK_MANAGER, REPORT_REPAIR
    var model: String
    /// A repair request filled in for the tenant to check and send (absent from older servers).
    var repair: RepairDraft?

    struct RepairDraft: Codable, Hashable {
        var title: String
        var description: String?
        var trade: String
        var urgency: String
    }
}

extension PMPService {
    /// `history`: the conversation so far, oldest first (the server uses the last few turns).
    func askAboutHome(leaseId: String, question: String, history: [(fromTenant: Bool, text: String)]) async throws -> HomeAnswer {
        struct Turn: Encodable { let fromTenant: Bool; let text: String }
        struct Ask: Encodable { let leaseId: String; let question: String; let history: [Turn] }
        return try await api.post("/v1/assistant/ask-lease", body: Ask(
            leaseId: leaseId, question: question,
            history: history.suffix(6).map { Turn(fromTenant: $0.fromTenant, text: String($0.text.prefix(1500))) }))
    }

    /// Hands the question, with the conversation so far, to the managers.
    func handOff(leaseId: String, question: String, history: [(fromTenant: Bool, text: String)]) async throws -> Int {
        struct Turn: Encodable { let fromTenant: Bool; let text: String }
        struct Ask: Encodable { let leaseId: String; let question: String; let history: [Turn] }
        struct Told: Decodable { let managersTold: Int }
        let told: Told = try await api.post("/v1/assistant/ask-lease/hand-off", body: Ask(
            leaseId: leaseId, question: question,
            history: history.suffix(6).map { Turn(fromTenant: $0.fromTenant, text: String($0.text.prefix(1500))) }))
        return told.managersTold
    }

    /// The signed lease the manager attached (not one a tenant uploaded), newest first.
    func signedLease(leaseId: String, parties: Set<String>) async throws -> Document? {
        let all: [Document] = try await api.get("/v1/documents", query: ["ownerType": "LEASE", "ownerId": leaseId])
        return all.filter { $0.kind == "LEASE_AGREEMENT" && $0.status == "AVAILABLE" && !parties.contains($0.uploadedBy ?? "") }
            .max { $0.createdAt < $1.createdAt }
    }
}
