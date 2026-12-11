import AuthenticationServices
import SwiftUI

/// Pays each rent charge on its due day from a saved method, up to a limit the tenant sets: a
/// charge above the limit (a rent increase, a large fee) waits for them instead.
struct AutopayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    /// The system's web sign-in sheet, for an action that needs a recent sign-in.
    private func signInSheet(_ url: URL) async throws -> URL {
        try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "com.pmp.app",
                                                        preferredBrowserSession: .ephemeral)
    }
    @Environment(\.dismiss) private var dismiss
    let lease: Lease

    @State private var methods: [PaymentMethod] = []
    @State private var methodId: String?
    @State private var limit: Decimal?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Pay from") {
                    if methods.isEmpty {
                        Text("Add a payment method by paying once first.").foregroundStyle(.secondary)
                    }
                    Picker("Method", selection: $methodId) {
                        ForEach(methods) { Text($0.title).tag(Optional($0.id)) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section {
                    TextField("Up to", value: $limit, format: .currency(code: lease.monthlyRent.currency))
                        .keyboardType(.decimalPad)
                } header: {
                    Text("Up to")
                } footer: {
                    Text("A charge above this is not paid automatically; you pay it yourself.")
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Autopay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Turn on") { Task { await save() } }
                        .disabled(busy || methodId == nil || (limit ?? 0) <= 0)
                }
            }
            .task {
                limit = limit ?? lease.monthlyRent.amount
                do {
                    methods = try await model.service.paymentMethods()
                    methodId = methodId ?? methods.first?.id
                } catch {
                    self.error = AppModel.describe(error)
                }
            }
        }
    }

    private func save() async {
        guard let methodId, let limit else { return }
        busy = true
        defer { busy = false }
        do {
            let _: Autopay = try await model.withRecentSignIn(authenticate: signInSheet) {
                try await model.service.setAutopay(lease.id, methodId: methodId, maxAmount: limit,
                                                   currency: lease.monthlyRent.currency)
            }
            dismiss()
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}
