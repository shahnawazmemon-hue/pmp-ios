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
    var id: String { orgId }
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
