import Foundation

/// A credit and background check a property manager asked an applicant for. The applicant reads the
/// disclosure, agrees, gives their details and pays the fee; the report comes back to the manager.
struct MyScreening: Codable, Hashable, Identifiable {
    var id: String
    var listingTitle: String
    var checks: [String]
    var fee: Money
    /// AWAITING_APPLICANT, PAYMENT_FAILED, PAID, ORDERED, COMPLETE, FAILED, CANCELLED or EXPIRED
    var status: String
    var requestedAt: String
    var expiresAt: String
    var consentedAt: String?
    var completedAt: String?
    var failure: String?
    var disclosure: Disclosure

    struct Disclosure: Codable, Hashable {
        var version: String
        var provider: String
        var providerContact: String
        var text: String
    }

    var waitingForMe: Bool { status == "AWAITING_APPLICANT" || status == "PAYMENT_FAILED" }

    static let checkNames = ["CREDIT": "credit report and score", "CRIMINAL": "criminal convictions",
                             "EVICTION": "eviction records", "IDENTITY": "identity check"]
}

/// What the screening service needs. The SSN goes to it and is not kept by the platform.
struct ConsentForm: Encodable {
    var agree = false
    var signature = ""
    var firstName = ""
    var middleName = ""
    var lastName = ""
    var dateOfBirth = ""
    var ssn = ""
    var street = ""
    var city = ""
    var state = ""
    var postalCode = ""
    var providerToken: String?
}

struct ScreeningCardSetup: Decodable {
    var provider: String
    var clientSecret: String?
    var publishableKey: String?
}

/// The screening service's report: facts, no verdict. Nil parts were not checked.
struct ScreeningReport: Codable, Hashable {
    var applicantName: String
    var providerContact: String
    var providerRef: String
    var sample: Bool
    var completedAt: String
    var identity: Identity?
    var credit: Credit?
    var evictions: [Eviction]?
    var criminal: [Conviction]?

    struct Identity: Codable, Hashable { var verified: Bool; var notes: [String] }
    struct Credit: Codable, Hashable {
        var score: Int?
        var scoreModel: String?
        var factors: [String]
        var openAccounts: Int
        var collections: Int
        var collectionsOwed: Money
        var bankruptcies: Int
        var latePayments24Months: Int
        var monthlyDebt: Money
        var note: String?
    }
    struct Eviction: Codable, Hashable { var filedOn: String; var court: String; var plaintiff: String; var amount: Money?; var outcome: String }
    struct Conviction: Codable, Hashable {
        var offenseOn: String; var offense: String; var severity: String; var jurisdiction: String; var disposition: String
    }
}

extension PMPService {
    func myScreenings() async throws -> [MyScreening] { try await api.get("/v1/me/screenings", sendOrg: false) }

    func myScreening(_ id: String) async throws -> MyScreening { try await api.get("/v1/me/screenings/\(id)", sendOrg: false) }

    func screeningCardSetup(_ id: String) async throws -> ScreeningCardSetup {
        struct Empty: Encodable {}
        return try await api.post("/v1/me/screenings/\(id)/card-setup", body: Empty(), sendOrg: false)
    }

    /// One key per attempt: a retry after a lost answer is not a second charge.
    func consent(_ id: String, form: ConsentForm, idempotencyKey: String) async throws -> MyScreening {
        try await api.post("/v1/me/screenings/\(id)/consent", body: form, headers: ["Idempotency-Key": idempotencyKey],
                           sendOrg: false)
    }

    func myScreeningReport(_ id: String) async throws -> ScreeningReport {
        try await api.get("/v1/me/screenings/\(id)/report", sendOrg: false)
    }
}
