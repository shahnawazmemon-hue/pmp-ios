import Foundation

/// OpenID Connect with Keycloak: authorization code + PKCE in the system's web sign-in sheet, then
/// the token endpoint. No third-party library.
struct OIDCClient {
    let config: AppConfig
    var session: URLSession = .shared

    struct Endpoints: Decodable {
        let authorization_endpoint: URL
        let token_endpoint: URL
        let end_session_endpoint: URL?
    }

    enum Failure: LocalizedError {
        case cancelled
        case badCallback(String)
        case tokenEndpoint(Int, String)

        var errorDescription: String? {
            switch self {
            case .cancelled: "Sign-in was cancelled."
            case .badCallback(let why): "Sign-in did not finish: \(why)"
            case .tokenEndpoint(let status, let body): "Keycloak refused the sign-in (\(status)). \(body)"
            }
        }
    }

    func endpoints() async throws -> Endpoints {
        let url = config.issuer.appending(path: ".well-known/openid-configuration")
        let (data, response) = try await session.data(from: url)
        try Self.check(response, data)
        return try JSONDecoder().decode(Endpoints.self, from: data)
    }

    /// The URL to open in the sign-in sheet, with the values to check and redeem the answer.
    /// `prompt: "login"` asks for the password (and second step) even when Keycloak remembers the person;
    /// `loginHint` fills in who.
    /// `acrValues: "mfa"` asks for two steps: Keycloak asks for an authenticator code (or to add one).
    func authorizationRequest(_ endpoints: Endpoints, prompt: String? = nil,
                              loginHint: String? = nil, acrValues: String? = nil) -> (url: URL, state: String, pkce: PKCE) {
        let pkce = PKCE()
        let state = PKCE.random(bytes: 16)
        var components = URLComponents(url: endpoints.authorization_endpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "redirect_uri", value: config.redirectURI.absoluteString),
            URLQueryItem(name: "scope", value: config.scope),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        if let prompt { components.queryItems?.append(URLQueryItem(name: "prompt", value: prompt)) }
        if let loginHint { components.queryItems?.append(URLQueryItem(name: "login_hint", value: loginHint)) }
        if let acrValues { components.queryItems?.append(URLQueryItem(name: "acr_values", value: acrValues)) }
        return (components.url!, state, pkce)
    }

    /// Checks the sheet's answer (com.pmp.app:/oauth2redirect?code=...&state=...) and redeems the code.
    func redeem(callback: URL, expectedState: String, pkce: PKCE, endpoints: Endpoints) async throws -> Tokens {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = item("error") { throw Failure.badCallback(item("error_description") ?? error) }
        guard item("state") == expectedState else { throw Failure.badCallback("the answer did not match this sign-in") }
        guard let code = item("code") else { throw Failure.badCallback("no authorization code") }
        return try await tokenRequest(endpoints.token_endpoint, [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": config.redirectURI.absoluteString,
            "client_id": config.clientID,
            "code_verifier": pkce.verifier,
        ], keepingRefresh: nil)
    }

    func refresh(_ tokens: Tokens) async throws -> Tokens {
        guard let refreshToken = tokens.refreshToken else { throw Failure.tokenEndpoint(400, "No refresh token") }
        let endpoints = try await endpoints()
        return try await tokenRequest(endpoints.token_endpoint, [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": config.clientID,
        ], keepingRefresh: refreshToken)
    }

    private func tokenRequest(_ url: URL, _ form: [String: String], keepingRefresh: String?) async throws -> Tokens {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formBody(form)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw Failure.tokenEndpoint(status, String(data: data, encoding: .utf8) ?? "")
        }
        struct Answer: Decodable {
            let access_token: String
            let refresh_token: String?
            let id_token: String?
            let expires_in: Double
        }
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        return Tokens(accessToken: answer.access_token, refreshToken: answer.refresh_token ?? keepingRefresh,
                      idToken: answer.id_token, expiresAt: Date.now.addingTimeInterval(answer.expires_in))
    }

    static func formBody(_ form: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return form.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
            .data(using: .utf8)!
    }

    private static func check(_ response: URLResponse, _ data: Data) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw Failure.tokenEndpoint(status, String(data: data, encoding: .utf8) ?? "")
        }
    }
}
