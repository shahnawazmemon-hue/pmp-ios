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

extension PMPService {
    /// Whether an assistant is set up; false when it cannot be asked.
    func assistantEnabled() async -> Bool {
        struct Status: Decodable { let enabled: Bool }
        return (try? await api.get("/v1/assistant") as Status)?.enabled ?? false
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
