import CryptoKit
import Foundation

/// Proof Key for Code Exchange (RFC 7636): the app proves at the token endpoint that it started the
/// sign-in, so an intercepted code is useless to anyone else.
struct PKCE {
    let verifier: String
    let challenge: String

    init() {
        self.init(verifier: PKCE.random(bytes: 32))
    }

    init(verifier: String) {
        self.verifier = verifier
        self.challenge = PKCE.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func random(bytes: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        return base64URL(Data((0..<bytes).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
