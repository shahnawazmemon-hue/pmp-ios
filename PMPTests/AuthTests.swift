import Foundation
import Testing
@testable import PMP

@MainActor
struct AuthTests {

    @Test func pkceChallengeIsTheVerifiersSHA256InBase64URL() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mJ92K9WK5HMS7c6QF1WiFp0eFgQ5Eqk")
        #expect(pkce.challenge == "2GRfceeMcimHt0vta-DQN2NwfR9FAZNNId_wNLNYjhQ")
    }

    @Test func everySignInGetsItsOwnVerifierAndState() {
        let a = PKCE(), b = PKCE()
        #expect(a.verifier != b.verifier)
        #expect(a.verifier.count >= 43)              // RFC 7636: 43 to 128 characters
        #expect(!a.verifier.contains("="))
    }

    @Test func theSignInRequestAsksForCodeWithPKCE() throws {
        let client = OIDCClient(config: .test)
        let endpoints = OIDCClient.Endpoints(
            authorization_endpoint: URL(string: "https://kc.test/realms/pmp/protocol/openid-connect/auth")!,
            token_endpoint: URL(string: "https://kc.test/realms/pmp/protocol/openid-connect/token")!,
            end_session_endpoint: nil)
        let request = client.authorizationRequest(endpoints)
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ name: String) -> String? { items.first { $0.name == name }?.value }
        #expect(item("response_type") == "code")
        #expect(item("client_id") == "pmp-ios")
        #expect(item("redirect_uri") == "com.pmp.app:/oauth2redirect")
        #expect(item("code_challenge_method") == "S256")
        #expect(item("code_challenge") == request.pkce.challenge)
        #expect(item("state") == request.state)
    }

    @Test func anAnswerForAnotherSignInIsRefused() async {
        let client = OIDCClient(config: .test)
        let endpoints = OIDCClient.Endpoints(authorization_endpoint: URL(string: "https://kc.test/auth")!,
                                             token_endpoint: URL(string: "https://kc.test/token")!,
                                             end_session_endpoint: nil)
        let callback = URL(string: "com.pmp.app:/oauth2redirect?code=abc&state=someone-else")!
        await #expect(throws: OIDCClient.Failure.self) {
            try await client.redeem(callback: callback, expectedState: "mine", pkce: PKCE(), endpoints: endpoints)
        }
    }

    @Test func formBodiesAreEncoded() {
        let body = String(decoding: OIDCClient.formBody(["redirect_uri": "com.pmp.app:/oauth2redirect", "a": "b c"]), as: UTF8.self)
        #expect(body == "a=b%20c&redirect_uri=com.pmp.app%3A%2Foauth2redirect")
    }

    @Test func theProfileComesFromTheTokensPayload() {
        let jwt = "eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiAidS0xIiwgIm5hbWUiOiAiVGVuYW50IE9uZSIsICJlbWFpbCI6ICJ0ZW5hbnQxQGV4YW1wbGUuY29tIn0.sig"
        let profile = AppModel.profile(from: jwt)
        #expect(profile.name == "Tenant One")
        #expect(profile.email == "tenant1@example.com")
        #expect(profile.subject == "u-1")
    }

    @Test func tokensAreFreshUntilHalfAMinuteBeforeTheyExpire() {
        #expect(Tokens(accessToken: "a", expiresAt: .now.addingTimeInterval(120)).isFresh)
        #expect(!Tokens(accessToken: "a", expiresAt: .now.addingTimeInterval(10)).isFresh)
    }
}

extension AppConfig {
    static let test = AppConfig(apiBaseURL: URL(string: "https://api.test")!,
                                issuer: URL(string: "https://kc.test/realms/pmp")!,
                                clientID: "pmp-ios",
                                redirectURI: URL(string: "com.pmp.app:/oauth2redirect")!,
                                testPayments: true)
}

extension Tokens {
    init(accessToken: String, expiresAt: Date) {
        self.init(accessToken: accessToken, refreshToken: nil, idToken: nil, expiresAt: expiresAt)
    }
}
