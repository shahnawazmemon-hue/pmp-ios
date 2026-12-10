import Foundation

/// The calls the app makes, typed. Each matches an API endpoint (see pmp-backend's README).
struct PMPService {
    let api: APIClient

    func organizations() async throws -> [Membership] {
        try await api.get("/v1/me/organizations", sendOrg: false)
    }

    // ---- leases ----

    func myLeases() async throws -> [Lease] { try await api.get("/v1/me/leases") }

    func lease(_ id: String) async throws -> Lease { try await api.get("/v1/leases/\(id)") }

    func balance(_ leaseId: String) async throws -> LeaseBalance { try await api.get("/v1/leases/\(leaseId)/balance") }

    func charges(_ leaseId: String) async throws -> [Charge] { try await api.get("/v1/leases/\(leaseId)/charges") }

    func payments(_ leaseId: String) async throws -> [Payment] { try await api.get("/v1/leases/\(leaseId)/payments") }

    // ---- paying ----

    func paymentMethods() async throws -> [PaymentMethod] { try await api.get("/v1/me/payment-methods") }

    /// The API's fake payment provider takes "fake_tok_bank"; a real provider's SDK makes the token.
    func addPaymentMethod(type: String, providerToken: String) async throws -> PaymentMethod {
        struct Body: Encodable { let type: String; let providerToken: String }
        return try await api.post("/v1/me/payment-methods", body: Body(type: type, providerToken: providerToken))
    }

    /// One key per attempt the person makes: a retry after a lost answer is not a second payment.
    func pay(leaseId: String, methodId: String, amount: Decimal, currency: String, idempotencyKey: String) async throws -> Payment {
        struct Body: Encodable { let methodId: String; let amount: String; let currency: String }
        return try await api.post("/v1/leases/\(leaseId)/payments",
                                  body: Body(methodId: methodId, amount: Self.plain(amount), currency: currency),
                                  headers: ["Idempotency-Key": idempotencyKey])
    }

    // ---- maintenance ----

    func myRequests() async throws -> [ServiceRequest] { try await api.get("/v1/me/service-requests") }

    func report(lease: Lease, kind: ProblemKind, urgency: Urgency, title: String, description: String) async throws -> ServiceRequest {
        struct Body: Encodable {
            let propertyId: String; let leaseId: String; let category: String; let urgency: String
            let title: String; let description: String?
        }
        return try await api.post("/v1/service-requests", body: Body(
            propertyId: lease.propertyId, leaseId: lease.id, category: kind.rawValue, urgency: urgency.rawValue,
            title: title, description: description.isEmpty ? nil : description))
    }

    /// "1850.5" -> "1850.50": the API takes amounts as plain decimal strings.
    static func plain(_ amount: Decimal) -> String {
        var value = amount
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 2, .bankers)
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        formatter.usesGroupingSeparator = false
        return formatter.string(from: rounded as NSDecimalNumber) ?? "\(rounded)"
    }
}
