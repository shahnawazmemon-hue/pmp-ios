import Foundation

/// Before reporting: what is safe to try, and whether a visit may not be needed.
struct FirstAidAdvice: Codable, Hashable {
    var danger: Bool
    var dangerAdvice: String?
    var steps: [String]
    var oftenFixedWithoutVisit: Bool
    var trade: String
    var urgency: String
}

struct Translation: Codable, Hashable {
    var text: String
    var from: String?
    var to: String
}

struct MyProfile: Codable, Hashable {
    var intent: String?
    var language: String?
}

extension PMPService {
    func firstAid(leaseId: String, description: String) async throws -> FirstAidAdvice {
        struct Ask: Encodable { let leaseId: String; let description: String }
        return try await api.post("/v1/assistant/first-aid", body: Ask(leaseId: leaseId, description: String(description.prefix(1500))))
    }

    /// Into the reader's own language unless `to` is given.
    func translate(_ text: String, to: String? = nil) async throws -> Translation {
        struct Ask: Encodable { let text: String; let to: String? }
        return try await api.post("/v1/assistant/translate", body: Ask(text: String(text.prefix(4000)), to: to))
    }

    func myProfile() async throws -> MyProfile { try await api.get("/v1/me/profile", sendOrg: false) }

    func setLanguage(_ language: String?) async throws -> MyProfile {
        struct Body: Encodable { let language: String? }
        return try await api.put("/v1/me/language", body: Body(language: language), sendOrg: false)
    }
}

/// Your identity, checked by the ID service (an ID and a selfie); only the outcome and the name are kept.
struct MyIdentity: Codable, Hashable {
    var status: String
    var verifiedName: String?
    var test: Bool
    var error: String?
}

extension PMPService {
    func myIdentity() async throws -> MyIdentity { try await api.get("/v1/me/identity", sendOrg: false) }

    func startIdentity(name: String?) async throws -> (status: String, url: URL?) {
        struct Body: Encodable { let name: String? }
        struct Started: Decodable { let status: String; let url: String? }
        let s: Started = try await api.post("/v1/me/identity", body: Body(name: name), sendOrg: false)
        return (s.status, s.url.flatMap(URL.init(string:)))
    }

    func refreshIdentity() async throws -> MyIdentity {
        try await api.post("/v1/me/identity/refresh", body: APIClient.Empty(), sendOrg: false)
    }
}
