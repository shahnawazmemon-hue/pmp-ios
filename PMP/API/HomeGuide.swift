import Foundation

/// How things work at the tenant's home, written and published by the property manager.
struct HomeGuide: Codable, Hashable, Identifiable {
    struct Section: Codable, Hashable {
        var heading: String
        var text: String
    }

    var id: String
    var sections: [Section]
}

/// The latest bill against the one before: worked out by the server, worded by the assistant.
struct BillExplanation: Codable, Hashable {
    var month: String
    var previousMonth: String?
    var currency: String
    var total: Decimal
    var previousTotal: Decimal?
    var stillOwed: Decimal
    var reasons: [String]
    var answer: String
    var askManager: Bool
    var model: String?
}

extension PMPService {
    /// nil until the manager publishes one.
    func homeGuide(leaseId: String) async throws -> HomeGuide? {
        try await api.get("/v1/leases/\(leaseId)/welcome-guide")
    }

    func explainBill(leaseId: String, question: String) async throws -> BillExplanation {
        struct Ask: Encodable { let leaseId: String; let question: String? }
        return try await api.post("/v1/assistant/explain-bill",
                                  body: Ask(leaseId: leaseId, question: question.isEmpty ? nil : String(question.prefix(500))))
    }
}
