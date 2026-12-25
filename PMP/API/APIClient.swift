import Foundation

/// An error answer from the API (RFC 9457 problem details), with the API's stable code when it sent one.
struct APIError: LocalizedError, Equatable {
    let status: Int
    let code: String?
    let message: String

    var errorDescription: String? { message }

    /// The code of an answer asking the person to sign in again before an action (paying, payouts).
    static let recentSignIn = "auth.recent-sign-in"

    /// Signed in too long ago for this action: sign in again (prompt=login), then repeat it.
    var needsRecentSignIn: Bool { code == Self.recentSignIn }

    /// The code of an answer asking an admin or manager to sign in with two steps (an authenticator code).
    static let twoStep = "auth.two-step"

    /// Sign in again with two steps (acr_values=mfa), then repeat it.
    var needsTwoStep: Bool { code == Self.twoStep }

    static func from(status: Int, data: Data) -> APIError {
        struct Problem: Decodable { let detail: String?; let title: String?; let error: String?; let code: String? }
        let problem = try? JSONDecoder().decode(Problem.self, from: data)
        return APIError(status: status, code: problem?.code,
                        message: problem?.detail ?? problem?.title ?? problem?.error ?? defaultMessage(status))
    }

    static func defaultMessage(_ status: Int) -> String {
        switch status {
        case 401: "Your session has ended. Sign in again."
        case 403: "You do not have access to this."
        case 404: "Not found."
        case 409: "This changed in the meantime. Pull to refresh and try again."
        case 500...: "The server had a problem. Try again in a moment."
        default: "Request failed (\(status))."
        }
    }
}

/// The one way the app talks to the API: adds the access token (refreshed when needed) and the
/// chosen organization, and turns error answers into APIError.
final class APIClient {
    private let baseURL: URL
    private let urlSession: URLSession
    /// A valid access token, refreshing it if needed; nil when signed out.
    private let token: () async throws -> String?
    /// Called when the API refuses the token even after a refresh.
    private let unauthorized: () -> Void
    /// Called when the API asks this person (an admin or manager) to sign in with two steps.
    private let twoStepRequired: () -> Void
    var orgId: String?

    init(baseURL: URL, urlSession: URLSession = .shared, token: @escaping () async throws -> String?,
         unauthorized: @escaping () -> Void, twoStepRequired: @escaping () -> Void = {}) {
        self.baseURL = baseURL
        self.urlSession = urlSession
        self.token = token
        self.unauthorized = unauthorized
        self.twoStepRequired = twoStepRequired
    }

    /** The same client for one organization's calls, leaving the shared one as it is. */
    func scoped(to orgId: String) -> APIClient {
        let copy = APIClient(baseURL: baseURL, urlSession: urlSession, token: token, unauthorized: unauthorized,
                             twoStepRequired: twoStepRequired)
        copy.orgId = orgId
        return copy
    }

    func get<T: Decodable>(_ path: String, query: [String: String?] = [:], sendOrg: Bool = true) async throws -> T {
        try await send("GET", path, query: query, body: Optional<Empty>.none, headers: [:], sendOrg: sendOrg)
    }

    func post<T: Decodable, B: Encodable>(_ path: String, body: B, headers: [String: String] = [:],
                                          sendOrg: Bool = true) async throws -> T {
        try await send("POST", path, query: [:], body: body, headers: headers, sendOrg: sendOrg)
    }

    /// A small file sent with the request itself (a voice note), for the API to read and forget.
    func postFile<T: Decodable>(_ path: String, query: [String: String?] = [:], part: String, fileName: String,
                                contentType: String, data: Data) async throws -> T {
        let boundary = "pmp-\(UUID().uuidString)"
        return try await send("POST", path, query: query,
                              payload: Self.form(boundary: boundary, part: part, fileName: fileName, contentType: contentType, data: data),
                              contentType: "multipart/form-data; boundary=\(boundary)", headers: [:], sendOrg: true)
    }

    static func form(boundary: String, part: String, fileName: String, contentType: String, data: Data) -> Data {
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(part)\"; filename=\"\(fileName)\"\r\n".utf8))
        body.append(Data("Content-Type: \(contentType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }

    func put<T: Decodable, B: Encodable>(_ path: String, body: B, sendOrg: Bool = true) async throws -> T {
        try await send("PUT", path, query: [:], body: body, headers: [:], sendOrg: sendOrg)
    }

    func delete(_ path: String) async throws {
        let _: Empty? = try await send("DELETE", path, query: [:], body: Optional<Empty>.none, headers: [:], sendOrg: true)
    }

    struct Empty: Codable {}

    /// Sends a file to a signed upload link: no token and no organization, the signature is the permission.
    func upload(_ data: Data, to url: URL, headers: [String: String]) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (body, response) = try await urlSession.upload(for: request, from: data)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw APIError(status: status, code: nil, message: "The photo did not upload (\(status)).")
        }
        _ = body
    }

    func url(_ path: String, query: [String: String?]) -> URL {
        var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        let items = query.compactMap { key, value in value.map { URLQueryItem(name: key, value: $0) } }
            .sorted { $0.name < $1.name }
        components.queryItems = items.isEmpty ? nil : items
        return components.url!
    }

    private func send<T: Decodable, B: Encodable>(_ method: String, _ path: String, query: [String: String?], body: B?,
                                                  headers: [String: String], sendOrg: Bool) async throws -> T {
        try await send(method, path, query: query, payload: try body.map { try JSONEncoder().encode($0) },
                       contentType: "application/json", headers: headers, sendOrg: sendOrg)
    }

    private func send<T: Decodable>(_ method: String, _ path: String, query: [String: String?], payload: Data?,
                                    contentType: String, headers: [String: String], sendOrg: Bool) async throws -> T {
        var request = URLRequest(url: url(path, query: query))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let payload {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = payload
        }
        if sendOrg, let orgId { request.setValue(orgId, forHTTPHeaderField: "X-Org-Id") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let token = try await token() { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }

        let (data, response) = try await urlSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            // OAuth step-up (RFC 9470): the session is fine, this action needs a fresh sign-in
            let challenge = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "WWW-Authenticate") ?? ""
            if status == 401, challenge.contains("insufficient_user_authentication") {
                let answer = APIError.from(status: status, data: data)
                // acr_values="mfa": an admin or manager must sign in with two steps
                if challenge.contains("acr_values=\"mfa\"") {
                    twoStepRequired()
                    throw APIError(status: 401, code: APIError.twoStep, message: answer.message)
                }
                throw APIError(status: 401, code: APIError.recentSignIn, message: answer.message)
            }
            if status == 401 { unauthorized() }
            throw APIError.from(status: status, data: data)
        }
        if data.isEmpty || status == 204 {
            if let empty = Empty() as? T { return empty }
            if let none = Optional<Empty>.none as? T { return none }
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
