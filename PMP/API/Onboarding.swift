import Foundation

/// What brings someone here, asked once after they register.
enum Intent: String, Codable, CaseIterable, Identifiable {
    case MANAGER, TENANT, OWNER, PROSPECT, PROVIDER
    var id: String { rawValue }

    var title: String {
        switch self {
        case .MANAGER: "I manage rentals"
        case .TENANT: "I rent a home"
        case .OWNER: "I own a property someone manages"
        case .PROSPECT: "I'm looking for a home"
        case .PROVIDER: "I do repairs"
        }
    }

    var detail: String {
        switch self {
        case .MANAGER: "Landlords and property managers"
        case .TENANT: "Pay rent, report repairs and follow them"
        case .OWNER: "See how your property is doing"
        case .PROSPECT: "Browse homes for rent and apply"
        case .PROVIDER: "Get repair jobs near you"
        }
    }

    var symbol: String {
        switch self {
        case .MANAGER: "building.2"
        case .TENANT: "house"
        case .OWNER: "key"
        case .PROSPECT: "magnifyingglass"
        case .PROVIDER: "wrench.and.screwdriver"
        }
    }
}

struct PersonProfile: Codable, Hashable {
    var intent: Intent?
}

struct CreatedOrganization: Codable, Hashable {
    var id: String
    var name: String
}

extension PMPService {
    /// Joins every open invitation sent to the person's verified email address (a landlord invited them).
    func joinInvited() async throws -> [Membership] {
        try await api.post("/v1/me/invitations/join", body: APIClient.Empty(), sendOrg: false)
    }

    /// A code from a landlord or manager, such as "K7MQ-4XRP".
    func acceptCode(_ code: String) async throws -> Membership {
        struct Body: Encodable { let code: String }
        return try await api.post("/v1/invitations/accept-code", body: Body(code: code), sendOrg: false)
    }

    func createOrganization(_ name: String) async throws -> CreatedOrganization {
        struct Body: Encodable { let name: String }
        return try await api.post("/v1/organizations", body: Body(name: name), sendOrg: false)
    }

    func profile() async throws -> PersonProfile {
        try await api.get("/v1/me/profile", sendOrg: false)
    }

    func setIntent(_ intent: Intent) async throws -> PersonProfile {
        try await api.put("/v1/me/profile", body: PersonProfile(intent: intent), sendOrg: false)
    }
}
