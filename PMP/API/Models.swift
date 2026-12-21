import Foundation

// The API's JSON, as the backend's Java records produce it. Calendar dates and instants stay strings
// (see Format), ids are UUID strings, amounts JSON numbers.

struct Money: Codable, Hashable {
    var amount: Decimal
    var currency: String
}

struct Membership: Codable, Hashable, Identifiable {
    var orgId: String
    var orgName: String
    var role: String
    /// HOUSEHOLD: a homeowner's own house rather than a landlord's business (absent from older servers).
    var kind: String?
    var id: String { orgId }
    var household: Bool { kind == "HOUSEHOLD" }
}

struct Party: Codable, Hashable {
    var subject: String
    var email: String?
    var role: String
}

struct Lease: Codable, Hashable, Identifiable {
    var id: String
    var propertyId: String
    var unitId: String?
    var status: String              // DRAFT, ACTIVE, ENDED
    var startDate: String
    var endDate: String
    var monthlyRent: Money
    var dueDay: Int
    var securityDeposit: Money
    var parties: [Party]
    var moveOutDate: String?
    var endedOn: String?
}

struct LeaseBalance: Codable, Hashable {
    var leaseId: String
    var amountDue: Money
    var unappliedCredit: Money
}

struct Charge: Codable, Hashable, Identifiable {
    var id: String
    var kind: String                // RENT, DEPOSIT, LATE_FEE, DEDUCTION
    var periodStart: String
    var periodEnd: String
    var dueDate: String
    var amount: Money
    var amountPaid: Money
    var status: String              // OPEN, PARTIALLY_PAID, PAID, WAIVED

    var outstanding: Decimal { amount.amount - amountPaid.amount }
}

struct Payment: Codable, Hashable, Identifiable {
    var id: String
    var leaseId: String
    var methodId: String
    var rail: String
    var amount: Money
    var status: String              // PENDING, PROCESSING, SETTLED, FAILED, RETURNED
    var autopay: Bool
    var failureCode: String?
    var failureMessage: String?
    var createdAt: String
    var settledAt: String?
}

struct PaymentMethod: Codable, Hashable, Identifiable {
    var id: String
    var type: String                // CARD, ACH, WALLET
    var label: String?
    var last4: String?
    var expires: String?
    var canReceive: Bool
    var createdAt: String

    var title: String {
        let name = label ?? Format.label(type)
        return last4.map { "\(name) ••\($0)" } ?? name
    }
}

struct ServiceRequest: Codable, Hashable, Identifiable {
    var id: String
    var propertyId: String
    var unitId: String?
    var leaseId: String?
    var category: String
    var urgency: String             // EMERGENCY, URGENT, ROUTINE
    var title: String
    var description: String?
    var status: String              // OPEN, ASSIGNED, COMPLETED, CANCELLED
    var reportedBy: String
    var createdAt: String
    var dispatchDueAt: String
    var escalated: Bool
    var approval: String?           // PENDING, APPROVED, REJECTED; absent from older servers
    var decisionNote: String?       // why it was turned down, or the manager's note

    /// What the tenant sees: a manager approves every request before a provider is sent.
    var shownStatus: String {
        switch approval {
        case "PENDING" where status == "OPEN": "WAITING_FOR_APPROVAL"
        case "REJECTED": "TURNED_DOWN"
        default: status
        }
    }
}

/// What a tenant can report. The API's trades, in the words a tenant would use.
enum ProblemKind: String, CaseIterable, Identifiable, Codable {
    case PLUMBING, ELECTRICAL, HVAC, APPLIANCE, CARPENTRY, PAINTING, ROOFING, PEST_CONTROL, LOCKSMITH, GENERAL
    var id: String { rawValue }

    var title: String {
        switch self {
        case .PLUMBING: "Water, leaks, drains"
        case .ELECTRICAL: "Power, lights, outlets"
        case .HVAC: "Heating or cooling"
        case .APPLIANCE: "An appliance"
        case .CARPENTRY: "Doors, windows, cabinets"
        case .PAINTING: "Walls and paint"
        case .ROOFING: "Roof"
        case .PEST_CONTROL: "Pests"
        case .LOCKSMITH: "Locks and keys"
        case .GENERAL: "Something else"
        }
    }
}

enum Urgency: String, CaseIterable, Identifiable, Codable {
    case EMERGENCY, URGENT, ROUTINE
    var id: String { rawValue }

    var title: String {
        switch self {
        case .EMERGENCY: "Emergency: flooding, no heat in winter, a safety risk"
        case .URGENT: "Urgent: within a day"
        case .ROUTINE: "Routine: within a few days"
        }
    }
}

// ---- round 2: where, autopay, vendors ----

/// Where a lease is (GET /v1/leases/{id}/home).
struct Home: Codable, Hashable {
    var propertyId: String
    var line1: String
    var city: String
    var region: String?
    var postalCode: String?
    var countryCode: String?
    var unit: String?

    var street: String { unit.map { "\(line1), unit \($0)" } ?? line1 }
    var town: String { [city, region, postalCode].compactMap { $0 }.joined(separator: " ") }
}

struct Autopay: Codable, Hashable {
    var leaseId: String
    var methodId: String
    var maxAmount: Money
    var createdAt: String
}

struct Vendor: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var trades: [String]
}

struct WorkOrder: Codable, Hashable, Identifiable {
    var id: String
    var requestId: String
    var vendorId: String
    var status: String              // OFFERED, ACCEPTED, DECLINED, LAPSED, WITHDRAWN, IN_PROGRESS, COMPLETED
    var quote: Money?
    var invoice: Money?
    var notes: String?
    var offeredAt: String
    var acceptedAt: String?
    var checkedInAt: String?
    var completedAt: String?
    /// Offered by the platform (an emergency): it lapses at `answerBy` if not accepted.
    var autoOffered: Bool?
    var answerBy: String?
}

/// A vendor's rating for one job (GET /v1/work-orders/{id}/rating).
struct Rating: Codable, Hashable {
    var workOrderId: String
    var vendorId: String
    var stars: Int
    var comment: String?
    var ratedBy: String
    var ratedAt: String
}

/// A file on a request, a lease or a property (GET /v1/documents).
struct Document: Codable, Hashable, Identifiable {
    var id: String
    var ownerType: String
    var ownerId: String
    var kind: String                // PHOTO, VIDEO, INVOICE, ...
    var fileName: String
    var contentType: String
    var sizeBytes: Int
    var status: String              // PENDING_UPLOAD, PROCESSING (being scanned), AVAILABLE, REJECTED, EXPIRED
    var createdAt: String
    /// Who uploaded it (their subject); a lease's own tenants' uploads are not the signed lease
    var uploadedBy: String?
    /// Copies of a photo: "thumb" (480 px) and "display" (1600 px), upright and without metadata
    var renditions: [String]?

    var isReady: Bool { status == "AVAILABLE" }
}

/// Which copy of a photo to download; a missing copy gives the original.
enum Rendition: String {
    case thumb, display, original
}

struct UploadTicket: Codable, Hashable {
    var documentId: String
    var uploadUrl: URL
    var headers: [String: String]
    var expiresAt: String
}

struct DownloadLink: Codable, Hashable {
    var url: URL
    var expiresAt: String
}

/// A job as the vendor sees it (GET /v1/work-orders/{id}/job).
struct Job: Codable, Hashable {
    struct Place: Codable, Hashable {
        var line1: String
        var city: String
        var region: String?
        var postalCode: String?
        var latitude: Double
        var longitude: Double
    }

    var workOrder: WorkOrder
    var request: ServiceRequest
    var place: Place
    var unit: String?
}

struct VendorBill: Codable, Hashable, Identifiable {
    var id: String
    var amount: Money
    var invoicedOn: String
    var dueDate: String
    var status: String              // PENDING_APPROVAL, APPROVED, REJECTED, PAYING, PAID
    var rejectionReason: String?
    var paymentMethod: String?
    var paidOn: String?
}

struct Payout: Codable, Hashable, Identifiable {
    var id: String
    var reason: String?
    var amount: Money
    var status: String              // AWAITING_ACCOUNT, PROCESSING, PAID, CANCELLED
    var createdAt: String
    var paidAt: String?
    /// Kept by the platform on a marketplace provider's payout; they receive the amount less this.
    var platformFee: Money?
}

/// One message in the person's inbox here.
struct InboxMessage: Codable, Hashable, Identifiable {
    var id: String
    var messageClass: String        // EMERGENCY, LEGAL, TRANSACTIONAL, REMINDER, CONVERSATION
    var title: String
    var body: String?
    var link: String?
    var sendAt: String
    var readAt: String?

    var isUnread: Bool { readAt == nil }
}

/// What the app needs to show the payment provider's screens.
struct MethodSetup: Codable, Hashable {
    var provider: String            // "stripe", or "fake" (no screens: test tokens)
    var clientSecret: String?       // Stripe's sheet
    var publishableKey: String?
    var url: String?                // payout onboarding page
    var account: String?            // what to add once back from it
}


/// What the assistant made of a repair request's photos and words. A suggestion for the manager; the
/// tenant sees the summary, safety warnings and advice (never the cost).
struct Assessment: Codable, Hashable {
    var requestId: String
    var status: String              // PENDING, DONE, FAILED, OFF
    var trade: String?
    var urgency: String?
    var summary: String?
    var likelyCause: String?
    var safety: [String]
    var tenantAdvice: String?
    var confidence: String?
    var mediaCount: Int
    var error: String?
}
