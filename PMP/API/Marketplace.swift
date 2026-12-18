import Foundation

/// A repair provider in the marketplace: works for any organization once the platform has verified them.
struct Provider: Codable, Hashable {
    var id: String
    var businessName: String
    var contactName: String?
    var email: String?
    var phone: String
    var trades: [String]
    var baseLatitude: Double
    var baseLongitude: Double
    var serviceRadiusKm: Double
    var licenseNumber: String
    var licenseRegion: String?
    var licenseExpiresOn: String
    var insuranceCarrier: String
    var insurancePolicy: String
    var insuranceExpiresOn: String
    var status: String              // SUBMITTED, VERIFIED, REJECTED, SUSPENDED
    var reviewNote: String?
    var available: Bool
    var rating: Decimal?
    var ratingCount: Int?
}

/// What a provider tells the platform about themselves, signing up or changing it.
struct ProviderForm: Hashable {
    var businessName = ""
    var contactName = ""
    var email = ""
    var phone = ""
    var trades: Set<String> = []
    var baseLatitude: Double?
    var baseLongitude: Double?
    var serviceRadiusKm: Double = 25
    var licenseNumber = ""
    var licenseRegion = ""
    var licenseExpiresOn = ""
    var insuranceCarrier = ""
    var insurancePolicy = ""
    var insuranceExpiresOn = ""

    init() {}

    init(_ p: Provider) {
        businessName = p.businessName
        contactName = p.contactName ?? ""
        email = p.email ?? ""
        phone = p.phone
        trades = Set(p.trades)
        baseLatitude = p.baseLatitude
        baseLongitude = p.baseLongitude
        serviceRadiusKm = p.serviceRadiusKm
        licenseNumber = p.licenseNumber
        licenseRegion = p.licenseRegion ?? ""
        licenseExpiresOn = p.licenseExpiresOn
        insuranceCarrier = p.insuranceCarrier
        insurancePolicy = p.insurancePolicy
        insuranceExpiresOn = p.insuranceExpiresOn
    }

    /// What is still missing, in the order the form asks for it; nil when it can be sent.
    var missing: String? {
        if businessName.trimmed.isEmpty { return "your business name" }
        if phone.trimmed.isEmpty { return "a phone number" }
        if trades.isEmpty { return "at least one trade" }
        if baseLatitude == nil || baseLongitude == nil { return "where you work from" }
        if licenseNumber.trimmed.isEmpty || licenseExpiresOn.isEmpty { return "your licence number and expiry" }
        if insuranceCarrier.trimmed.isEmpty || insurancePolicy.trimmed.isEmpty || insuranceExpiresOn.isEmpty {
            return "your insurer, policy number and expiry"
        }
        return nil
    }

    /// The body the API takes: blank optional fields left out, trades in a stable order.
    struct Body: Encodable {
        let businessName: String
        let contactName: String?
        let email: String?
        let phone: String
        let trades: [String]
        let baseLatitude: Double
        let baseLongitude: Double
        let serviceRadiusKm: Double
        let licenseNumber: String
        let licenseRegion: String?
        let licenseExpiresOn: String
        let insuranceCarrier: String
        let insurancePolicy: String
        let insuranceExpiresOn: String
    }

    var body: Body {
        Body(businessName: businessName.trimmed, contactName: contactName.trimmed.nilIfEmpty,
             email: email.trimmed.nilIfEmpty, phone: phone.trimmed, trades: trades.sorted(),
             baseLatitude: baseLatitude ?? 0, baseLongitude: baseLongitude ?? 0, serviceRadiusKm: serviceRadiusKm,
             licenseNumber: licenseNumber.trimmed, licenseRegion: licenseRegion.trimmed.nilIfEmpty,
             licenseExpiresOn: licenseExpiresOn, insuranceCarrier: insuranceCarrier.trimmed,
             insurancePolicy: insurancePolicy.trimmed, insuranceExpiresOn: insuranceExpiresOn)
    }
}

/// A provider's payout from one organization (collect it there).
struct ProviderPayout: Codable, Hashable, Identifiable {
    var orgId: String
    var payout: Payout
    var id: String { payout.id }

    /// What reaches the provider: the invoice less the platform's fee.
    var net: Money {
        guard let fee = payout.platformFee else { return payout.amount }
        return Money(amount: payout.amount.amount - fee.amount, currency: payout.amount.currency)
    }
}

/// The platform's own space for providers' payout accounts, which serve every organization.
enum Marketplace {
    static let space = "00000000-0000-7000-8000-00000000f001"
}

/// One of a provider's jobs, with the organization it is for (sent as X-Org-Id to act on it).
struct ProviderJob: Codable, Hashable, Identifiable {
    var orgId: String
    var workOrder: WorkOrder
    var id: String { workOrder.id }
}

/// Every trade a provider can offer, in a provider's words.
enum ProviderTrade: String, CaseIterable, Identifiable {
    case PLUMBING, ELECTRICAL, HVAC, APPLIANCE, CARPENTRY, PAINTING, ROOFING, PEST_CONTROL, LOCKSMITH,
         CLEANING, LANDSCAPING, GENERAL
    var id: String { rawValue }

    var title: String {
        switch self {
        case .HVAC: "Heating and cooling (HVAC)"
        case .PEST_CONTROL: "Pest control"
        case .GENERAL: "General handyman"
        default: Format.label(rawValue)
        }
    }
}

extension PMPService {
    /// Nil until the person signs up as a provider.
    func myProvider() async throws -> Provider? {
        do {
            return try await api.get("/v1/marketplace/me", sendOrg: false) as Provider
        } catch let error as APIError where error.status == 404 {
            return nil
        }
    }

    func signUpProvider(_ form: ProviderForm) async throws -> Provider {
        try await api.post("/v1/marketplace/me", body: form.body, sendOrg: false)
    }

    func updateProvider(_ form: ProviderForm) async throws -> Provider {
        try await api.put("/v1/marketplace/me", body: form.body, sendOrg: false)
    }

    func setOnline(_ online: Bool) async throws -> Provider {
        struct Body: Encodable { let available: Bool }
        return try await api.put("/v1/marketplace/me/availability", body: Body(available: online), sendOrg: false)
    }

    /// Payouts from every organization, newest first, each showing the platform's fee.
    func marketplacePayouts() async throws -> [ProviderPayout] {
        try await api.get("/v1/marketplace/me/payouts", sendOrg: false)
    }

    /// Jobs from every organization the provider works for, newest first.
    func marketplaceJobs() async throws -> [ProviderJob] {
        try await api.get("/v1/marketplace/me/work-orders", sendOrg: false)
    }
}

/// A licence or insurance certificate the provider uploaded for the platform's review.
struct ProviderCertificate: Codable, Hashable, Identifiable {
    var documentId: String
    var kind: String        // LICENSE or INSURANCE
    var fileName: String
    var contentType: String
    var status: String      // PROCESSING while checked for malware, then AVAILABLE or REJECTED
    var addedAt: String
    var id: String { documentId }
}

extension PMPService {
    /// Only the provider and the platform's reviewers can see these.
    func myCertificates() async throws -> [ProviderCertificate] {
        try await api.get("/v1/marketplace/me/certificates", sendOrg: false)
    }

    /// A PDF or photo of a licence (LICENSE) or insurance certificate (INSURANCE): signed upload, straight to storage, checked.
    func uploadCertificate(_ data: Data, kind: String, contentType: String, name: String) async throws -> ProviderCertificate {
        struct Body: Encodable {
            let kind: String
            let fileName: String
            let contentType: String
            let sizeBytes: Int
        }
        let ticket: UploadTicket = try await api.post("/v1/marketplace/me/certificates/uploads", body: Body(
            kind: kind, fileName: name, contentType: contentType, sizeBytes: data.count), sendOrg: false)
        try await api.upload(data, to: ticket.uploadUrl, headers: ticket.headers)
        return try await api.post("/v1/marketplace/me/certificates/\(ticket.documentId)/complete",
                                  body: APIClient.Empty(), sendOrg: false)
    }
}

/// A provider's year through the marketplace, in one currency. {@code fees + received = invoiced}.
struct ProviderEarnings: Codable, Hashable {
    var year: Int
    var currency: String
    var jobsPaid: Int
    var invoiced: Decimal
    var fees: Decimal
    var received: Decimal
    var jobsWaiting: Int
    var waiting: Decimal
}

extension PMPService {
    func marketplaceEarnings(year: Int? = nil) async throws -> [ProviderEarnings] {
        try await api.get("/v1/marketplace/me/earnings", query: ["year": year.map(String.init)], sendOrg: false)
    }
}
