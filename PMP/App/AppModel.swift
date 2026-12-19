import AuthenticationServices
import Foundation
import Observation
import UIKit
import UserNotifications

/// The signed-in session: tokens (kept in the Keychain, refreshed when they run out), the person's
/// organizations and the one the app works in, and the API client that uses both.
@Observable
final class AppModel {
    enum Phase: Equatable { case starting, signedOut, signedIn }

    private(set) var phase: Phase = .starting
    private(set) var memberships: [Membership] = []
    private(set) var organization: Membership?
    /// The vendors this person signs in for here: when any, the app shows their jobs.
    private(set) var vendors: [Vendor] = []
    /// Set once the person signs up as a marketplace provider: the app then shows their Work tab.
    private(set) var provider: Provider?
    private(set) var profile = Profile()
    /// The API asked this person (an admin or manager here) to sign in with two steps.
    var needsTwoStep = false
    /// Goes up after each sign-in again, so screens load once more with the new token.
    private(set) var signInRevision = 0
    /// A vendor's trip to a job: their position shared until they check in, also in the background.
    let trips = TripSharing()
    var signInError: String?
    /// A tapped notification (or inbox message) asks to show this; MainTabs picks its tab, and the
    /// tab's screen opens it and clears it.
    var route: Route?
    /// Unread inbox messages in this organization: the Inbox tab's number and the app icon's.
    private(set) var unread = 0

    let config: AppConfig
    @ObservationIgnored private let oidc: OIDCClient
    @ObservationIgnored private let store: TokenStore
    @ObservationIgnored private var tokens: Tokens?
    @ObservationIgnored private var refreshing: Task<Tokens, Error>?
    @ObservationIgnored private(set) var api: APIClient!
    /// This phone's push token from Apple, once it gave one.
    @ObservationIgnored private var pushToken: String?

    var service: PMPService { PMPService(api: api) }

    /// Calls in one organization (or the marketplace space), whatever the app is working in.
    func service(in orgId: String) -> PMPService { PMPService(api: api.scoped(to: orgId)) }

    struct Profile: Equatable {
        var name: String?
        var email: String?
        var subject: String?
    }

    init(config: AppConfig = .current, store: TokenStore = TokenStore()) {
        self.config = config
        self.oidc = OIDCClient(config: config)
        self.store = store
        self.api = APIClient(
            baseURL: config.apiBaseURL,
            token: { [weak self] in try await self?.accessToken() },
            unauthorized: { [weak self] in self?.signOut() },
            twoStepRequired: { [weak self] in self?.needsTwoStep = true })
    }

    // ---- starting and signing in ----

    func start() async {
        guard phase == .starting else { return }
        guard let saved = store.load() else {
            phase = .signedOut
            return
        }
        tokens = saved
        profile = Self.profile(from: saved.idToken ?? saved.accessToken)
        await enter()
    }

    /// `authenticate` shows Keycloak in the system's sign-in sheet and returns where it sent the person back to.
    func signIn(authenticate: (URL) async throws -> URL) async {
        signInError = nil
        do {
            let endpoints = try await oidc.endpoints()
            let request = oidc.authorizationRequest(endpoints)
            let callback = try await authenticate(request.url)
            let fresh = try await oidc.redeem(callback: callback, expectedState: request.state, pkce: request.pkce,
                                              endpoints: endpoints)
            tokens = fresh
            store.save(fresh)
            profile = Self.profile(from: fresh.idToken ?? fresh.accessToken)
            await enter()
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // The person closed the sheet: nothing to report
        } catch {
            signInError = Self.describe(error)
        }
    }

    /**
     Signs the same person in again, asking for their password even when Keycloak remembers them, for an
     action that needs a recent sign-in. Keeps the organization and everything on screen. Throws when the
     person cancels or signs in as someone else.
     */
    func signInAgain(twoSteps: Bool = false, authenticate: (URL) async throws -> URL) async throws {
        let endpoints = try await oidc.endpoints()
        let request = oidc.authorizationRequest(endpoints, prompt: "login", loginHint: profile.email,
                                                acrValues: twoSteps ? "mfa" : nil)
        let callback = try await authenticate(request.url)
        let fresh = try await oidc.redeem(callback: callback, expectedState: request.state, pkce: request.pkce,
                                          endpoints: endpoints)
        let who = Self.profile(from: fresh.idToken ?? fresh.accessToken)
        guard who.subject == profile.subject else {
            throw APIError(status: 401, code: nil, message: "That was another account. Sign in as \(profile.email ?? "yourself") to go on.")
        }
        tokens = fresh
        store.save(fresh)
        if twoSteps { needsTwoStep = false }
        signInRevision += 1
    }

    /// Runs `operation`; when the API asks for a recent sign-in, signs in again and runs it once more.
    func withRecentSignIn<T>(authenticate: (URL) async throws -> URL,
                             _ operation: () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch let error as APIError where error.needsRecentSignIn {
            try await signInAgain(authenticate: authenticate)
            return try await operation()
        } catch let error as APIError where error.needsTwoStep {
            try await signInAgain(twoSteps: true, authenticate: authenticate)
            return try await operation()
        }
    }

    /// Carries on sharing a trip the app was closed during (iOS relaunches it in the background for this).
    private func resumeTrip() {
        trips.resume { [weak self] trip, location in
            guard let self else { throw CancellationError() }
            let service = trip.orgId.map { self.service(in: $0) } ?? self.service
            return try await service.reportPosition(trip.workOrderId, latitude: location.coordinate.latitude,
                                                    longitude: location.coordinate.longitude,
                                                    accuracy: location.horizontalAccuracy)
        }
    }

    func signOut() {
        trips.stop()
        needsTwoStep = false
        forgetThisPhone()
        refreshing?.cancel()
        refreshing = nil
        tokens = nil
        store.clear()
        memberships = []
        organization = nil
        vendors = []
        provider = nil
        api.orgId = nil
        route = nil
        setUnread(0)
        profile = Profile()
        phase = .signedOut
    }

    // ---- organizations ----

    func choose(_ membership: Membership) {
        organization = membership
        api.orgId = membership.orgId
        UserDefaults.standard.set(membership.orgId, forKey: Self.orgKey)
        vendors = []
        Task { await loadVendors() }
        refreshUnread()
    }

    func loadVendors() async {
        vendors = (try? await service.myVendors()) ?? []
    }

    // ---- the marketplace ----

    func loadProvider() async {
        if let mine = try? await service.myProvider() { provider = mine }
    }

    func providerChanged(_ mine: Provider) {
        let first = provider == nil
        provider = mine
        if first { Task { await registerPhone() } }   // job offers come by push
    }

    /**
     A marketplace provider opening a job: its organization's calls carry that organization (they are not
     a member, so the API lets them in there for their jobs only). Nil goes back to the person's own.
     */
    func workIn(_ orgId: String?) {
        api.orgId = orgId ?? organization?.orgId
    }

    /// Joined an organization (a code, or one just started): it appears and becomes the one the app works in.
    func joined(_ orgId: String) async {
        guard let all = try? await service.organizations() else { return }
        memberships = all
        if let membership = all.first(where: { $0.orgId == orgId }) { choose(membership) }
    }

    private func enter() async {
        do {
            // A landlord who invited this person's verified email address has already connected them
            _ = try? await service.joinInvited()
            memberships = try await service.organizations()
            let remembered = UserDefaults.standard.string(forKey: Self.orgKey)
            if let chosen = memberships.first(where: { $0.orgId == remembered }) ?? memberships.first {
                choose(chosen)
            }
            await loadProvider()
            phase = .signedIn
            refreshUnread()
            resumeTrip()
            await enablePush()
        } catch let error as APIError where error.status == 401 {
            signOut()
        } catch {
            // Offline or the API is down: stay signed in; screens show the error and retry
            phase = .signedIn
            signInError = Self.describe(error)
        }
    }

    // ---- push notifications ----

    /// Signed in: ask once whether the app may notify; when it may, get this phone's token from Apple
    /// (it arrives in pushTokenReceived, on every launch).
    func enablePush() async {
        let center = UNUserNotificationCenter.current()
        let status = await withCheckedContinuation { (done: CheckedContinuation<UNAuthorizationStatus, Never>) in
            center.getNotificationSettings { done.resume(returning: $0.authorizationStatus) }
        }
        switch status {
        case .notDetermined:
            guard (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true else { return }
        case .authorized, .provisional, .ephemeral:
            break
        default:
            return   // the person said no; Settings can change that
        }
        UIApplication.shared.registerForRemoteNotifications()
    }

    func pushTokenReceived(_ token: String) {
        pushToken = token
        Task { await registerPhone() }
    }

    /// Tells the API this phone receives the person's pushes. Quietly gives up: the next launch tries again.
    private func registerPhone() async {
        guard phase == .signedIn, organization != nil || provider != nil, let pushToken else { return }
        try? await service.registerDevice(token: pushToken, environment: Push.environment,
                                          bundleId: Bundle.main.bundleIdentifier)
    }

    /// Signing out: this phone stops getting the person's pushes. Uses the token still in hand, since
    /// signing out forgets it at once; if that token has already run out, the next person to sign in on
    /// this phone takes the device over.
    private func forgetThisPhone() {
        guard let pushToken, let access = tokens?.accessToken else { return }
        var request = URLRequest(url: api.url("/v1/me/devices/\(pushToken)", query: [:]))
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        if let orgId = api.orgId { request.setValue(orgId, forHTTPHeaderField: "X-Org-Id") }
        Task.detached { _ = try? await URLSession.shared.data(for: request) }
    }

    /// A tapped notification's link: show what it is about, in its organization (once signed in, if
    /// the app is just starting), and count what was said about it as read.
    func open(link: String?, orgId: String? = nil) {
        if let orgId, orgId != organization?.orgId, let membership = memberships.first(where: { $0.orgId == orgId }) {
            choose(membership)
        }
        guard let route = Push.route(for: link) else { return }
        self.route = route
        if let link { Task { await markRead(link: link) } }
    }

    // ---- inbox ----

    func refreshUnread() {
        Task {
            guard phase == .signedIn, organization != nil, let count = try? await service.unreadCount() else { return }
            setUnread(count)
        }
    }

    /// Everything (no link), or what was said about one thing.
    func markRead(link: String? = nil) async {
        guard phase == .signedIn, organization != nil, let count = try? await service.markAllRead(link: link) else { return }
        setUnread(count)
    }

    func setUnread(_ count: Int) {
        unread = count
        UNUserNotificationCenter.current().setBadgeCount(count) { _ in }
    }

    // ---- tokens ----

    /// A token the API will accept: the current one, or a refreshed one (one refresh at a time).
    private func accessToken() async throws -> String? {
        guard let current = tokens else { return nil }
        if current.isFresh { return current.accessToken }
        if let refreshing { return try await refreshing.value.accessToken }
        let task = Task { try await oidc.refresh(current) }
        refreshing = task
        defer { refreshing = nil }
        do {
            let fresh = try await task.value
            tokens = fresh
            store.save(fresh)
            return fresh.accessToken
        } catch {
            if case OIDCClient.Failure.tokenEndpoint(let status, _) = error, (400..<500).contains(status) {
                signOut()   // the session ended at Keycloak: sign in again
            }
            throw error
        }
    }

    // ---- helpers ----

    private static let orgKey = "pmp.organization"

    /// The name and email in a JWT's payload. Only shown to the person, never trusted for anything.
    static func profile(from jwt: String) -> Profile {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return Profile() }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return Profile() }
        return Profile(name: claims["name"] as? String ?? claims["preferred_username"] as? String,
                       email: claims["email"] as? String, subject: claims["sub"] as? String)
    }

    static func describe(_ error: Error) -> String {
        if let sheet = error as? ASWebAuthenticationSessionError, sheet.code == .canceledLogin {
            return "Sign-in was cancelled, so nothing was done."
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .secureConnectionFailed:
                return "This phone does not trust the server's certificate. Install the LAN's CA (see README)."
            case .notConnectedToInternet, .cannotConnectToHost, .timedOut, .cannotFindHost:
                return "Cannot reach the server. Check the Wi-Fi and that you are on the same network."
            default:
                break
            }
        }
        return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
