import AuthenticationServices
import SwiftUI

struct AccountView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    /// The system's web sign-in sheet, for an action that needs a recent sign-in.
    private func signInSheet(_ url: URL) async throws -> URL {
        try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "com.pmp.app",
                                                        preferredBrowserSession: .ephemeral)
    }
    @State private var payoutAccount: PaymentMethod?
    @State private var choosingPayoutAccount = false
    @State private var error: String?
    @State private var becomingProvider = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Name", value: model.profile.name ?? "—")
                    LabeledContent("Email", value: model.profile.email ?? "—")
                }
                if model.memberships.count > 1 {
                    Section("Property manager") {
                        ForEach(model.memberships) { membership in
                            Button {
                                model.choose(membership)
                            } label: {
                                HStack {
                                    Text(membership.orgName).foregroundStyle(.primary)
                                    Spacer()
                                    if membership.orgId == model.organization?.orgId {
                                        Image(systemName: "checkmark").foregroundStyle(.tint)
                                    }
                                }
                            }
                        }
                    }
                } else if let organization = model.organization {
                    Section("Property manager") { Text(organization.orgName) }
                }
                Section {
                    LabeledContent("Send to", value: payoutAccount?.title ?? "Ask each time")
                    Button(payoutAccount == nil ? "Choose a bank account" : "Change") { choosingPayoutAccount = true }
                    if let error { Text(error).foregroundStyle(.red) }
                } header: {
                    Text("Money owed to you")
                } footer: {
                    Text("Deposit refunds and payments for your invoices go straight to this account.")
                }
                if model.provider == nil {
                    Section {
                        Button("Work as a repair provider") { becomingProvider = true }
                    } footer: {
                        Text("Licensed and insured? Get repair jobs near you from property managers on the platform.")
                    }
                }
                if model.memberships.contains(where: { $0.household || $0.role == "ADMIN" || $0.role == "MANAGER" }) {
                    IdentitySection()
                }
                if model.organization != nil {
                    Section {
                        NavigationLink("Notifications") { NotificationSettingsView() }
                    }
                }
                LanguageSection()
                Section {
                    Button("Sign out", role: .destructive) { model.signOut() }
                }
                Section {
                    LabeledContent("Server", value: model.config.apiBaseURL.host() ?? "")
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                }
            }
            .navigationTitle("Account")
            .task(id: model.organization?.orgId) { payoutAccount = try? await model.service.payoutAccount() }
            .sheet(isPresented: $becomingProvider) { ProviderFormView(existing: nil) }
            .sheet(isPresented: $choosingPayoutAccount) {
                ReceivingAccountPicker(title: "Payouts go to") { methodId in
                    do {
                        payoutAccount = try await model.withRecentSignIn(authenticate: signInSheet) {
                            try await model.service.setPayoutAccount(methodId)
                        }
                        error = nil
                    } catch {
                        self.error = AppModel.describe(error)
                    }
                }
            }
        }
    }
}
