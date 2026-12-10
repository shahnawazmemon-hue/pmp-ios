import Foundation

/// Where the app finds the API and Keycloak: from Info.plist, which takes them from the build
/// configuration's .xcconfig (Config/Debug.xcconfig, Config/Release.xcconfig).
struct AppConfig {
    let apiBaseURL: URL
    let issuer: URL
    let clientID: String
    let redirectURI: URL
    /// What the app asks Keycloak for; offline_access keeps it signed in past a Keycloak session.
    var scope = "openid profile email offline_access"
    /// Debug builds against the API's fake payment provider: offer a test bank account.
    let testPayments: Bool

    static let current = AppConfig(bundle: .main)

    init(apiBaseURL: URL, issuer: URL, clientID: String, redirectURI: URL, testPayments: Bool) {
        self.apiBaseURL = apiBaseURL
        self.issuer = issuer
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.testPayments = testPayments
    }

    init(bundle: Bundle) {
        func value(_ key: String) -> String {
            guard let text = bundle.object(forInfoDictionaryKey: key) as? String, !text.isEmpty else {
                fatalError("Info.plist has no \(key): check Config/*.xcconfig and run xcodegen generate")
            }
            return text
        }
        func url(_ key: String) -> URL {
            guard let url = URL(string: value(key)) else { fatalError("\(key) is not a URL: \(value(key))") }
            return url
        }
        self.init(apiBaseURL: url("PMPAPIBaseURL"), issuer: url("PMPIssuer"), clientID: value("PMPClientID"),
                  redirectURI: url("PMPRedirectURI"),
                  testPayments: (bundle.object(forInfoDictionaryKey: "PMPTestPayments") as? String) == "YES")
        if let scope = bundle.object(forInfoDictionaryKey: "PMPScope") as? String, !scope.isEmpty { self.scope = scope }
    }
}
