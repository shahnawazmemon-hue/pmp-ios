import AuthenticationServices
import SwiftUI

/// What a property owner is owed, where it is paid to, and how each statement adds up.
struct OwnerAccountView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var account: Loadable<OwnerAccount> = .loading
    @State private var bank: PaymentMethod?
    @State private var choosing = false
    @State private var error: String?

    var body: some View {
        LoadableView(state: account, retry: load) { account in
            List {
                Section {
                    LabeledContent("Owed to you", value: Self.usd(account.balance))
                    if account.paying > 0 { LabeledContent("On its way", value: Self.usd(account.paying)) }
                } footer: {
                    Text("Your share of the rent, less repairs and the manager's fee, on approved statements.")
                }
                Section("Where you're paid") {
                    if let bank { Text(bank.title) } else { Text("Choose a bank account, so money owed to you can be sent.") }
                    Button(bank == nil ? "Choose a bank account" : "Change") { choosing = true }
                    if let error { Text(error).font(.caption).foregroundStyle(.red) }
                }
                Section("Statements") {
                    if account.statements.isEmpty {
                        Text("None yet. Your manager approves them, usually each month, and you get a message.").foregroundStyle(.secondary)
                    }
                    ForEach(account.statements) { statement in
                        NavigationLink {
                            OwnerStatementView(runId: statement.runId)
                        } label: {
                            LabeledContent("To \(Format.day(statement.through))", value: Self.usd(statement.amount))
                        }
                    }
                }
                if !account.payments.isEmpty {
                    Section("Payments to you") {
                        ForEach(account.payments) { payment in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(Self.usd(payment.amount))
                                    Text(Self.how(payment)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                StatusBadge(status: payment.status)
                            }
                        }
                    }
                }
            }
            .refreshable { await load() }
        }
        .navigationTitle("My property income")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(isPresented: $choosing) {
            ReceivingAccountPicker(title: "Payouts go to") { methodId in
                do {
                    bank = try await model.withRecentSignIn(authenticate: signInSheet) { try await model.service.setPayoutAccount(methodId) }
                    error = nil
                } catch {
                    self.error = AppModel.describe(error)
                }
            }
        }
    }

    static func usd(_ amount: Decimal) -> String { Format.money(amount, currency: "USD") }

    /// "Check 1042, Dec 5, 2026"
    static func how(_ payment: OwnerAccount.Payment) -> String {
        let method = switch payment.method {
        case "PAYOUT": "To your bank account"
        case "CHECK": "Check"
        case "BANK_TRANSFER": "Bank transfer"
        case "CASH": "Cash"
        default: "Paid another way"
        }
        let named = [method, payment.method == "PAYOUT" ? nil : payment.reference].compactMap { $0 }.joined(separator: " ")
        return payment.paidOn.map { "\(named), \(Format.day($0))" } ?? named
    }

    private func signInSheet(_ url: URL) async throws -> URL {
        try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "com.pmp.app",
                                                        preferredBrowserSession: .ephemeral)
    }

    private func load() async {
        do {
            account = .loaded(try await model.service.ownerAccount())
            bank = try await model.service.payoutAccount()
        } catch {
            if account.value == nil { account = .failed(AppModel.describe(error)) } else { self.error = AppModel.describe(error) }
        }
    }
}

/// How one statement adds up, property by property.
struct OwnerStatementView: View {
    @Environment(AppModel.self) private var model
    let runId: String
    @State private var statement: Loadable<OwnerStatement> = .loading

    var body: some View {
        LoadableView(state: statement, retry: load) { statement in
            List {
                Section {
                    LabeledContent("Yours", value: OwnerAccountView.usd(statement.amount)).font(.headline)
                } footer: {
                    Text("\(Format.day(statement.from)) to \(Format.day(statement.through)), by money received and paid. Tenants' deposits are left out.")
                }
                ForEach(statement.properties) { property in
                    Section(property.address) {
                        ForEach(Array(property.lines.enumerated()), id: \.offset) { _, line in
                            LabeledContent(line.note, value: OwnerAccountView.usd(line.amount))
                        }
                        LabeledContent("To the owners", value: OwnerAccountView.usd(property.toOwners)).bold()
                        ForEach(property.shares, id: \.self) { share in
                            LabeledContent("Yours, \(share.percent.formatted())%", value: OwnerAccountView.usd(share.amount)).bold()
                        }
                    }
                }
            }
        }
        .navigationTitle("Statement")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do {
            statement = .loaded(try await model.service.ownerStatement(runId))
        } catch {
            statement = .failed(AppModel.describe(error))
        }
    }
}
