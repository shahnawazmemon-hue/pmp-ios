import Foundation

/// Rent owed split into payments, offered by the manager for the tenant to agree to.
struct PaymentPlan: Codable, Hashable, Identifiable {
    struct Installment: Codable, Hashable {
        var due: String
        var amount: Decimal
    }

    var id: String
    var leaseId: String
    var total: Decimal
    var currency: String
    var installments: [Installment]
    var status: String
    var note: String?
    var paid: Decimal?
    var dueSoFar: Decimal?
    var nextDue: String?
}

extension PMPService {
    /// nil when the lease has no plan.
    func paymentPlan(leaseId: String) async throws -> PaymentPlan? {
        try await api.get("/v1/leases/\(leaseId)/payment-plan")
    }

    func acceptPaymentPlan(leaseId: String, planId: String) async throws -> PaymentPlan {
        try await api.post("/v1/leases/\(leaseId)/payment-plan/\(planId)/accept", body: APIClient.Empty())
    }
}
