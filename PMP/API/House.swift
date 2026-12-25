import Foundation

/// A homeowner's own house (an organization of kind HOUSEHOLD): its costs and bills.
struct HouseCost: Codable, Hashable, Identifiable {
    var id: String
    var category: String
    var payee: String
    var amount: Money
    var billDate: String
    var dueOn: String?
    var paidOn: String?
    var taxTag: String?
    var taxAmount: Decimal?
    var source: String

    var unpaid: Bool { paidOn == nil }

    static let categories: [(value: String, label: String)] = [
        ("ELECTRICITY", "Electricity"), ("GAS", "Gas"), ("WATER", "Water"), ("SEWER_TRASH", "Sewer and trash"),
        ("INTERNET", "Internet"), ("PHONE", "Phone"), ("PROPERTY_TAX", "Property tax"), ("MORTGAGE", "Mortgage"),
        ("INSURANCE", "Home insurance"), ("HOA", "HOA dues"), ("REPAIR", "Repair"), ("IMPROVEMENT", "Improvement"),
        ("OTHER", "Other"),
    ]

    static func label(_ category: String) -> String {
        categories.first { $0.value == category }?.label ?? category.capitalized
    }
}

/// What a bill says, read by the assistant. The homeowner checks it before saving.
struct HouseBillDraft: Codable, Hashable {
    struct Amount: Codable, Hashable { var amount: Decimal; var currency: String }
    var payee: String?
    var category: String?
    var total: Amount?
    var billDate: String?
    var dueDate: String?
    var usage: Decimal?
    var usageUnit: String?
    var accountEnding: String?
    var taxPart: Amount?
    var notes: [String]
}

struct CostInput: Encodable {
    var category: String
    var payee: String
    var description: String?
    var amount: Decimal
    var currency: String
    var billDate: String
    var dueOn: String?
    var paidOn: String?
    var usage: Decimal?
    var usageUnit: String?
    var taxTag: String?
    var taxAmount: Decimal?
    var documentId: String?
    var read: Bool
}

extension PMPService {
    func houseCosts(unpaid: Bool? = nil) async throws -> [HouseCost] {
        try await api.get("/v1/house/costs", query: ["unpaid": unpaid.map { $0 ? "true" : "false" }, "limit": "100"])
    }

    func addCost(_ input: CostInput) async throws -> HouseCost {
        try await api.post("/v1/house/costs", body: input)
    }

    func markPaid(_ costId: String) async throws -> HouseCost {
        try await api.post("/v1/house/costs/\(costId)/paid", body: APIClient.Empty())
    }

    /// The bill (a photo as JPEG, or a PDF) is kept with the house, checked for malware, then read.
    func readHouseBill(_ data: Data, contentType: String, name: String, houseId: String,
                       wait: Duration = .seconds(2)) async throws -> (documentId: String, draft: HouseBillDraft) {
        struct Upload: Encodable {
            let ownerType = "PROPERTY"
            let ownerId: String
            let kind = "RECEIPT"
            let fileName: String
            let contentType: String
            let sizeBytes: Int
        }
        let ticket: UploadTicket = try await api.post("/v1/documents/uploads", body: Upload(
            ownerId: houseId, fileName: name, contentType: contentType, sizeBytes: data.count))
        try await api.upload(data, to: ticket.uploadUrl, headers: ticket.headers)
        var doc: Document = try await api.post("/v1/documents/\(ticket.documentId)/complete", body: APIClient.Empty())
        for _ in 0..<30 where doc.status == "PROCESSING" {
            try await Task.sleep(for: wait)
            let all: [Document] = try await api.get("/v1/documents", query: ["ownerType": "PROPERTY", "ownerId": houseId])
            doc = all.first { $0.id == doc.id } ?? doc
        }
        guard doc.status == "AVAILABLE" else {
            throw APIError(status: 422, code: "document.unchecked", message: "The bill could not be checked; try again")
        }
        struct Read: Encodable { let documentId: String; let currency: String? }
        let draft: HouseBillDraft = try await api.post("/v1/assistant/read-house-bill", body: Read(documentId: doc.id, currency: nil))
        return (doc.id, draft)
    }
}

/// A utility bill well above the usual, with what to check (often a leak).
struct UsageSpike: Codable, Hashable {
    var costId: String
    var category: String
    var billDate: String
    var percentAbove: Int
    var summary: String
    var whatToCheck: [String]
}

struct HouseUsage: Codable, Hashable {
    var category: String
    var spikes: [UsageSpike]
}

extension PMPService {
    func houseUsage() async throws -> [HouseUsage] { try await api.get("/v1/house/usage") }
}
