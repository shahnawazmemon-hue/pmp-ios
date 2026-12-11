import AuthenticationServices
import SwiftUI

/// Pays an amount on the lease with one of the person's saved methods. Each attempt carries one
/// idempotency key: if the answer is lost and they tap again, the API does not charge twice.
struct PayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    /// The system's web sign-in sheet, for an action that needs a recent sign-in.
    private func signInSheet(_ url: URL) async throws -> URL {
        try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "com.pmp.app",
                                                        preferredBrowserSession: .ephemeral)
    }
    @Environment(\.dismiss) private var dismiss
    let lease: Lease
    let suggested: Decimal

    @State private var amount: Decimal?
    @State private var methods: Loadable<[PaymentMethod]> = .loading
    @State private var methodId: String?
    @State private var attempt = UUID().uuidString
    @State private var busy = false
    @State private var error: String?
    @State private var done: Payment?

    var body: some View {
        NavigationStack {
            Form {
                if let done {
                    Section {
                        Label(done.status == "SETTLED" ? "Paid" : "Payment on its way", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green).font(.headline)
                        Text(done.status == "PROCESSING"
                             ? "Bank payments take a few days to clear. It shows as processing until then."
                             : "\(Format.money(done.amount)) received.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section("Amount") {
                        TextField("Amount", value: $amount, format: .currency(code: lease.monthlyRent.currency))
                            .keyboardType(.decimalPad)
                            .font(.title2)
                    }
                    Section("From") {
                        switch methods {
                        case .loading:
                            ProgressView()
                        case .failed(let message):
                            Text(message).foregroundStyle(.red)
                        case .loaded(let list):
                            if list.isEmpty {
                                Text("No payment method yet.").foregroundStyle(.secondary)
                            }
                            Picker("Pay with", selection: $methodId) {
                                ForEach(list) { method in Text(method.title).tag(Optional(method.id)) }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                            if model.config.testPayments {
                                Button("Add a test bank account") { Task { await addTestBank() } }
                            }
                        }
                    }
                    if let error {
                        Section { Text(error).foregroundStyle(.red) }
                    }
                }
            }
            .navigationTitle("Pay rent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(done == nil ? "Cancel" : "Done") { dismiss() }
                }
                if done == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Pay") { Task { await pay() } }
                            .disabled(busy || methodId == nil || (amount ?? 0) <= 0)
                    }
                }
            }
            .task {
                if amount == nil { amount = suggested > 0 ? suggested : lease.monthlyRent.amount }
                await loadMethods()
            }
        }
    }

    private func loadMethods() async {
        do {
            let list = try await model.service.paymentMethods()
            methods = .loaded(list)
            if methodId == nil { methodId = list.first?.id }
        } catch {
            methods = .failed(AppModel.describe(error))
        }
    }

    private func addTestBank() async {
        do {
            let added: PaymentMethod = try await model.withRecentSignIn(authenticate: signInSheet) {
                try await model.service.addPaymentMethod(type: "ACH", providerToken: "fake_tok_bank")
            }
            await loadMethods()
            methodId = added.id
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func pay() async {
        guard let methodId, let amount else { return }
        busy = true
        defer { busy = false }
        do {
            // Paying needs a sign-in from the last few minutes: asked here when it is older
            let payment: Payment = try await model.withRecentSignIn(authenticate: signInSheet) {
                try await model.service.pay(leaseId: lease.id, methodId: methodId, amount: amount,
                                            currency: lease.monthlyRent.currency, idempotencyKey: attempt)
            }
            if payment.status == "FAILED" {
                // Declined by the bank or card network: nothing was taken; another attempt is a new payment
                error = payment.failureMessage ?? "The payment was declined."
                attempt = UUID().uuidString
            } else {
                done = payment
                error = nil
            }
        } catch let failure as APIError where failure.status == 422 || failure.status == 402 {
            // Declined or refused: a new attempt may succeed with another method or amount
            error = failure.message
            attempt = UUID().uuidString
        } catch {
            // Lost answer or server trouble: keep the key, so trying again cannot pay twice
            self.error = AppModel.describe(error) + " Tap Pay again: you will not be charged twice."
        }
    }
}
