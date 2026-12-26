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
    /// For several utilities on one bill: what each came to.
    var parts: [BillPart]?

    var unpaid: Bool { paidOn == nil }

    static let categories: [(value: String, label: String)] = [
        ("UTILITIES", "Several utilities on one bill"), ("ELECTRICITY", "Electricity"), ("GAS", "Gas"), ("WATER", "Water"), ("SEWER_TRASH", "Sewer and trash"),
        ("INTERNET", "Internet"), ("PHONE", "Phone"), ("PROPERTY_TAX", "Property tax"), ("MORTGAGE", "Mortgage"),
        ("INSURANCE", "Home insurance"), ("HOA", "HOA dues"), ("REPAIR", "Repair"), ("IMPROVEMENT", "Improvement"),
        ("OTHER", "Other"),
    ]

    /// What may be a part of a combined bill.
    static let partCategories = categories.filter { ["ELECTRICITY", "GAS", "WATER", "SEWER_TRASH", "INTERNET", "PHONE"].contains($0.value) }

    static func label(_ category: String) -> String {
        categories.first { $0.value == category }?.label ?? category.capitalized
    }
}

/// One utility's share of a combined bill (a city's, for electricity, water, sewer and refuse).
struct BillPart: Codable, Hashable {
    var category: String
    var amount: Decimal
    var usage: Decimal?
    var usageUnit: String?

    static func total(_ parts: [BillPart]) -> Decimal { parts.reduce(0) { $0 + $1.amount } }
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
    var parts: [BillPart]?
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
    var parts: [BillPart]?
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
    struct BillLines: Decodable { let parts: [BillPart]; let notes: [String] }

    /// Only what each utility came to, from a combined bill already kept with the house.
    func readBillParts(_ documentId: String) async throws -> BillLines {
        struct Read: Encodable { let documentId: String }
        return try await api.post("/v1/assistant/read-bill-parts", body: Read(documentId: documentId))
    }

    func houseUsage() async throws -> [HouseUsage] { try await api.get("/v1/house/usage") }
}

/// One way to save, from the house's own bills; `low` and `high` a year, or neither when the bills can't say.
struct SavingIdea: Codable, Hashable {
    var title: String
    var detail: String
    var low: Decimal?
    var high: Decimal?
    var source: String?
    var sourceUrl: String?

    func saves(_ currency: String) -> String? { Self.range(low, high, currency) }

    static func range(_ low: Decimal?, _ high: Decimal?, _ currency: String) -> String? {
        guard let low, let high else { return nil }
        let to = Format.whole(high, currency: currency)
        if low == high { return "About \(to) a year" }
        return low == 0 ? "Up to \(to) a year" : "\(Format.whole(low, currency: currency)) to \(to) a year"
    }
}

/// Two years of what the house cost by month, how each utility is moving, and where money could be saved.
struct HouseInsights: Codable, Hashable {
    struct Month: Codable, Hashable {
        /// "2026-12"
        var month: String
        /// A combined bill counts under each of its utilities, its fees under UTILITIES.
        var byCategory: [String: Decimal]
    }

    struct Trend: Codable, Hashable {
        var kind: String
        var percent: Int
        var summary: String
    }

    struct Savings: Codable, Hashable {
        var low: Decimal?
        var high: Decimal?
        var ideas: [SavingIdea]
        var needs: [String]
    }

    var currency: String
    /// The last 24, oldest first
    var months: [Month]
    var trends: [Trend]
    var savings: Savings
}

extension PMPService {
    func houseInsights() async throws -> HouseInsights { try await api.get("/v1/house/insights") }
}

/// A verified marketplace pro who works near the house.
struct HousePro: Codable, Hashable, Identifiable {
    var providerId: String
    var businessName: String
    var trades: [String]
    var distanceKm: Double
    var rating: Decimal?
    var ratingCount: Int
    var licensed: Bool
    var insured: Bool
    var vendorId: String?
    var id: String { providerId }
}

/// One of the homeowner's own pros: from the open market, or someone they know (no account: they call them).
struct MyPro: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var trades: [String]
    var phone: String?
    var userSubject: String?
    var licenseExpiresOn: String?
    var insuranceExpiresOn: String?
    var rating: Decimal?
    var ratingCount: Int
    var active: Bool

    /// Licence or insurance known to have run out: they can't be sent a job.
    func expired(on day: String) -> Bool {
        [licenseExpiresOn, insuranceExpiresOn].contains { $0.map { $0 < day } ?? false }
    }
}

extension PMPService {
    /// The homeowner's own pros who do this trade.
    func myPros(trade: String) async throws -> [MyPro] {
        let all: [MyPro] = try await api.get("/v1/vendors")
        return all.filter { $0.active && $0.trades.contains(trade) }
    }

    func sendJob(_ requestId: String, toVendor vendorId: String) async throws {
        struct Assign: Encodable { let vendorId: String }
        let _: APIClient.Empty = try await api.post("/v1/service-requests/\(requestId)/assign", body: Assign(vendorId: vendorId))
    }

    /// To everyone nearby at once, their own pros first; the first to accept gets it. Returns how many were asked.
    func offerNearby(_ requestId: String) async throws -> Int {
        struct Offered: Decodable { let offered: Int }
        let answer: Offered = try await api.post("/v1/service-requests/\(requestId)/offer-nearby", body: APIClient.Empty())
        return answer.offered
    }

    /// From a pro who doesn't answer or didn't come.
    func takeBack(_ requestId: String, reason: String) async throws {
        struct Reason: Encodable { let reason: String }
        let _: ServiceRequest = try await api.post("/v1/service-requests/\(requestId)/take-back", body: Reason(reason: reason))
    }

    /// Fixed without a job here.
    func closeRepair(_ requestId: String) async throws {
        let _: ServiceRequest = try await api.post("/v1/service-requests/\(requestId)/close", body: APIClient.Empty())
    }

    func repair(_ requestId: String) async throws -> ServiceRequest { try await api.get("/v1/service-requests/\(requestId)") }

    /// Every repair at the household's house, whoever in the household reported it.
    func houseRequests() async throws -> [ServiceRequest] { try await api.get("/v1/service-requests") }

    /// Reported by the homeowner: no landlord to approve it, so it is open at once.
    func reportAtHouse(_ houseId: String, kind: ProblemKind, urgency: Urgency, title: String, description: String) async throws -> ServiceRequest {
        struct Body: Encodable {
            let propertyId: String; let category: String; let urgency: String; let title: String; let description: String?
        }
        return try await api.post("/v1/service-requests", body: Body(propertyId: houseId, category: kind.rawValue,
                                                                    urgency: urgency.rawValue, title: title,
                                                                    description: description.isEmpty ? nil : description))
    }

    func firstAid(propertyId: String, description: String) async throws -> FirstAidAdvice {
        struct Ask: Encodable { let propertyId: String; let description: String }
        return try await api.post("/v1/assistant/first-aid", body: Ask(propertyId: propertyId, description: String(description.prefix(1500))))
    }

    func housePros(trade: String) async throws -> [HousePro] { try await api.get("/v1/house/pros", query: ["trade": trade]) }

    /// Adds the pro to the household's vendors (if not yet) and sends them this repair.
    func sendJob(_ requestId: String, to pro: HousePro) async throws {
        var vendorId = pro.vendorId
        if vendorId == nil {
            let added: HousePro = try await api.post("/v1/house/pros/\(pro.providerId)/add", body: APIClient.Empty())
            vendorId = added.vendorId
        }
        guard let vendorId else { throw APIError(status: 422, code: "household.not-found", message: "That pro can't take jobs right now") }
        try await sendJob(requestId, toVendor: vendorId)
    }
}
