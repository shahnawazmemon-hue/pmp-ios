import AuthenticationServices
import SafariServices
import StripePaymentSheet
import SwiftUI

/// Adds a card or a bank account to pay with, in the payment provider's own sheet: card numbers and
/// bank logins go to Stripe, never to this app's server. With the API's fake provider (local builds),
/// it adds test methods instead.
struct AddPaymentMethodButtons: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    /// Called with the new method, once it is saved.
    let added: (PaymentMethod) async -> Void

    @State private var sheet: PaymentSheet?
    @State private var showingSheet = false
    @State private var pending: (type: String, setupIntent: String)?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Group {
            Button("Add a card") { Task { await start("CARD") } }
            Button("Add a bank account") { Task { await start("ACH") } }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .disabled(busy)
        .background {
            if let sheet {
                Color.clear.paymentSheet(isPresented: $showingSheet, paymentSheet: sheet) { result in
                    Task { await finished(result) }
                }
            }
        }
    }

    private func signInSheet(_ url: URL) async throws -> URL {
        try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "com.pmp.app",
                                                        preferredBrowserSession: .ephemeral)
    }

    private func start(_ type: String) async {
        busy = true
        defer { busy = false }
        error = nil
        do {
            let setup: MethodSetup = try await model.withRecentSignIn(authenticate: signInSheet) {
                try await model.service.setupPaymentMethod(type: type, receive: false)
            }
            guard setup.provider == "stripe" else {
                // The fake provider: its test tokens stand for what the sheet would make
                await save(type: type, token: type == "ACH" ? "fake_tok_bank" : "fake_tok_visa")
                return
            }
            guard let secret = setup.clientSecret, let key = setup.publishableKey else {
                error = "The payment provider is not set up on the server."
                return
            }
            STPAPIClient.shared.publishableKey = key
            var configuration = PaymentSheet.Configuration()
            configuration.merchantDisplayName = model.organization?.orgName ?? "PMP"
            configuration.allowsDelayedPaymentMethods = true     // bank debits take days to clear
            configuration.returnURL = "com.pmp.app://stripe-redirect"
            pending = (type, StripeSetup.setupIntentId(fromClientSecret: secret))
            sheet = PaymentSheet(setupIntentClientSecret: secret, configuration: configuration)
            showingSheet = true
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func finished(_ result: PaymentSheetResult) async {
        defer { sheet = nil }
        switch result {
        case .completed:
            guard let pending else { return }
            await save(type: pending.type, token: pending.setupIntent)
        case .canceled:
            break
        case .failed(let failure):
            error = failure.localizedDescription
        }
    }

    private func save(type: String, token: String) async {
        do {
            let method: PaymentMethod = try await model.withRecentSignIn(authenticate: signInSheet) {
                try await model.service.addPaymentMethod(type: type, providerToken: token)
            }
            await added(method)
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

/// Sets up where payouts go (vendors, owners, refunds): Stripe's own onboarding pages (who they are,
/// their bank account), then the account is added as their way to be paid.
struct SetUpPayoutsButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    /// Where the account goes: the organization the app works in, unless given (a provider's marketplace space).
    var service: PMPService?
    let added: (PaymentMethod) async -> Void

    private var api: PMPService { service ?? model.service }

    @State private var onboarding: WebPage?
    @State private var account: String?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Group {
            Button(busy ? "Setting up…" : "Set up payouts to my bank") { Task { await start() } }
                .disabled(busy)
            if let error { Text(error).foregroundStyle(.red) }
        }
        .sheet(item: $onboarding, onDismiss: { Task { await back() } }) { page in
            SafariView(url: page.url).ignoresSafeArea()
        }
    }

    private func signInSheet(_ url: URL) async throws -> URL {
        try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "com.pmp.app",
                                                        preferredBrowserSession: .ephemeral)
    }

    private func start() async {
        busy = true
        error = nil
        do {
            let setup: MethodSetup = try await model.withRecentSignIn(authenticate: signInSheet) {
                try await api.setupPaymentMethod(type: "ACH", receive: true)
            }
            guard setup.provider == "stripe" else {
                await save("fake_tok_bank")
                busy = false
                return
            }
            guard let link = setup.url.flatMap(URL.init(string:)), let account = setup.account else {
                error = "The payment provider is not set up on the server."
                busy = false
                return
            }
            self.account = account
            onboarding = WebPage(url: link)      // busy until they come back from Stripe's pages
        } catch {
            self.error = AppModel.describe(error)
            busy = false
        }
    }

    /// Back from Stripe's pages, finished or not: the API checks with Stripe whether payouts can go there.
    private func back() async {
        defer { busy = false }
        guard let account else { return }
        await save(account)
    }

    private func save(_ token: String) async {
        do {
            let method: PaymentMethod = try await model.withRecentSignIn(authenticate: signInSheet) {
                try await api.addPaymentMethod(type: "ACH", providerToken: token)
            }
            await added(method)
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

/// Stripe's onboarding pages in the app, with Safari's address bar and padlock.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

/// A page to show in a sheet.
struct WebPage: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

enum StripeSetup {
    /// "seti_123_secret_abc" → "seti_123": the SetupIntent the API checks with Stripe.
    static func setupIntentId(fromClientSecret secret: String) -> String {
        secret.components(separatedBy: "_secret_").first ?? secret
    }
}
