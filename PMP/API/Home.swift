import Foundation

/// A short line on the home page; `kind` says what it is (REPAIR, BILL, LEASE, JOB, CHARGE, LETTER, WARNING, APPLICATION).
struct HomeItem: Codable, Hashable {
    var kind: String
    var id: String?
    var title: String
    var detail: String?
    var amount: Money?
    var date: String?
    var status: String?
}

/// Everyone's home page (GET /v1/home): one section per way the person uses the platform; `roles` lists them, main first.
struct HomeDashboard: Codable, Hashable {
    struct Organization: Codable, Hashable {
        var id: String
        var name: String?
        var role: String
        var kind: String?
    }

    /// A homeowner's own house: what it costs and what needs doing.
    struct Homeowner: Codable, Hashable {
        var houseId: String?
        var address: String?
        var currency: String
        var thisMonth: Decimal
        var thisYear: Decimal
        var utilitiesThisYear: Decimal
        var unpaid: Int
        var dueSoon: [HomeItem]
        var openRepairs: Int
        var toApprove: [HomeItem]
    }

    struct Staff: Codable, Hashable {
        var canApprove: Bool
        var units: Int
        var occupied: Int
        var onNotice: Int
        var vacant: Int
        var occupancyPercent: Decimal?
        var monthlyRent: [String: Decimal]
        var owed: [String: Decimal]
        var leasesOwing: Int
        var openRepairs: Int
        var emergencies: Int
        var repairsAwaiting: Int
        var repairsToApprove: [HomeItem]
        var billsAwaiting: Int
        var billsToApprove: [HomeItem]
        var leasesEnding: Int
        var endingSoon: [HomeItem]
        var warnings: Int
        var topWarnings: [HomeItem]
        /// Possible fraud waiting for review (absent from servers before fraud detection).
        var riskOpen: Int?
        var riskHigh: Int?
        var riskFlags: [HomeItem]?
    }

    struct Owner: Codable, Hashable {
        var currency: String
        var month: Money?
        var monthExpenses: Money?
        var monthNet: Money?
        var yearIncome: Money?
        var yearExpenses: Money?
        var yearNet: Money?
        var yearCollected: Money?
        var properties: Int
        var units: Int
        var occupied: Int
        var vacant: Int
        var occupancyPercent: Decimal?
        var leasesEnding: [HomeItem]
        var openRepairs: [HomeItem]
        var repairCostsThisYear: Money?
        var letters: [HomeItem]
        /// Owed on approved statements; absent before the first one, and from older servers.
        var payoutBalance: Money?
        var payoutAccount: Bool?
    }

    struct TenantHome: Codable, Hashable, Identifiable {
        var leaseId: String
        var address: String?
        var unit: String?
        var owed: Money?
        var credit: Money?
        var nextCharge: HomeItem?
        var autopay: Bool
        var leaseEnds: String?
        var moveOut: String?
        var id: String { leaseId }
    }

    struct Tenant: Codable, Hashable {
        var homes: [TenantHome]
        var openRequests: [HomeItem]
    }

    struct Vendor: Codable, Hashable {
        var names: [String]
        var offered: Int
        var activeJobs: [HomeItem]
        var jobsDoneThisYear: Int
        var billsUnpaid: Int
        var billedUnpaid: [String: Decimal]
        var payoutsOnTheWay: [String: Decimal]
    }

    struct ProviderWork: Codable, Hashable {
        var id: String
        var businessName: String
        var status: String
        var reviewNote: String?
        var available: Bool
        var offered: Int
        var activeJobs: [HomeItem]
        var jobsDoneThisYear: Int
        var receivedThisYear: [String: Decimal]
        var feesThisYear: [String: Decimal]
        var onTheWay: [String: Decimal]
        var licenceExpires: String?
        var insuranceExpires: String?
    }

    struct Reviewer: Codable, Hashable {
        var waiting: Int
        var verified: Int
        var feesThisMonth: [String: Decimal]
        var payoutsThisMonth: Int
    }

    struct Applicant: Codable, Hashable {
        var applications: [HomeItem]
        /// Credit and background checks waiting for the applicant (absent from older servers).
        var screenings: [HomeItem]?
    }

    var organization: Organization?
    var roles: [String]
    var staff: Staff?
    var owner: Owner?
    var tenant: Tenant?
    var vendor: Vendor?
    var provider: ProviderWork?
    var reviewer: Reviewer?
    var applicant: Applicant?
    var homeowner: Homeowner?
    var unavailable: [String] = []
}

extension PMPService {
    /// With an organization, its sections too; without one, only those that belong to none (provider, reviewer, applicant).
    func home(inOrganization: Bool) async throws -> HomeDashboard {
        try await api.get("/v1/home", sendOrg: inOrganization)
    }

    /// A manager approves a repair as reported (the request page sets a cost limit or changes the trade).
    func approveRepair(_ requestId: String) async throws -> ServiceRequest {
        try await api.post("/v1/service-requests/\(requestId)/approve", body: APIClient.Empty())
    }

    func rejectRepair(_ requestId: String, reason: String) async throws -> ServiceRequest {
        struct Body: Encodable { let reason: String }
        return try await api.post("/v1/service-requests/\(requestId)/reject", body: Body(reason: reason))
    }

    func approveBill(_ billId: String) async throws -> VendorBill {
        try await api.post("/v1/bills/\(billId)/approve", body: APIClient.Empty())
    }

    func rejectBill(_ billId: String, reason: String) async throws -> VendorBill {
        struct Body: Encodable { let reason: String }
        return try await api.post("/v1/bills/\(billId)/reject", body: Body(reason: reason))
    }
}

extension Format {
    /// "$1,200.00 · €40.00", or a zero in the first currency when there is nothing.
    static func money(byCurrency amounts: [String: Decimal], empty: String = "None") -> String {
        guard !amounts.isEmpty else { return empty }
        return amounts.sorted { $0.key < $1.key }.map { money($0.value, currency: $0.key) }.joined(separator: " · ")
    }
}
