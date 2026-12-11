import AuthenticationServices
import SwiftUI

/// A vendor's jobs (offered and in progress first) and what they are owed.
struct JobsView: View {
    @Environment(AppModel.self) private var model
    @State private var orders: Loadable<[WorkOrder]> = .loading
    @State private var bills: [VendorBill] = []
    @State private var payouts: [Payout] = []
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            LoadableView(state: orders, retry: load) { orders in
                List {
                    let open = orders.filter { ["OFFERED", "ACCEPTED", "IN_PROGRESS"].contains($0.status) }
                    Section("To do") {
                        if open.isEmpty { Text("No open jobs.").foregroundStyle(.secondary) }
                        ForEach(open) { order in NavigationLink(value: order.id) { JobRow(order: order) } }
                    }
                    let waiting = payouts.filter { $0.status == "AWAITING_ACCOUNT" }
                    if !waiting.isEmpty {
                        Section("Money waiting for you") {
                            ForEach(waiting) { payout in CollectRow(payout: payout) { await load() } }
                        }
                    }
                    if !bills.isEmpty {
                        Section("Invoices") {
                            ForEach(bills) { bill in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(Format.money(bill.amount))
                                        Text("Invoiced \(Format.day(bill.invoicedOn))").font(.caption).foregroundStyle(.secondary)
                                        if let reason = bill.rejectionReason {
                                            Text(reason).font(.caption).foregroundStyle(.red)
                                        }
                                    }
                                    Spacer()
                                    StatusBadge(status: bill.status)
                                }
                            }
                        }
                    }
                    let done = orders.filter { !["OFFERED", "ACCEPTED", "IN_PROGRESS"].contains($0.status) }
                    if !done.isEmpty {
                        Section("Earlier") {
                            ForEach(done) { order in NavigationLink(value: order.id) { JobRow(order: order) } }
                        }
                    }
                }
                .refreshable { await load() }
            }
            .navigationTitle("Jobs")
            .navigationDestination(for: String.self) { JobView(workOrderId: $0) }
        }
        .task(id: model.organization?.orgId) { await load() }
        // A notification about a job: open it (the list refreshes behind it)
        .onChange(of: model.route, initial: true) { _, route in
            guard case .job(let id)? = route else { return }
            model.route = nil
            path = [id]
            Task { await load() }
        }
    }

    private func load() async {
        do {
            orders = .loaded(try await model.service.myWorkOrders())
            bills = (try? await model.service.myBills()) ?? []
            payouts = (try? await model.service.myPayouts()) ?? []
        } catch {
            orders = .failed(AppModel.describe(error))
        }
    }
}

private struct JobRow: View {
    @Environment(AppModel.self) private var model
    let order: WorkOrder
    @State private var job: Job?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(job?.request.title ?? "Job").font(.headline)
                Spacer()
                StatusBadge(status: order.status)
            }
            if let job {
                Text(job.place.line1 + (job.unit.map { ", unit \($0)" } ?? "")).font(.subheadline)
                Text(Format.label(job.request.urgency)).font(.caption)
                    .foregroundStyle(job.request.urgency == "EMERGENCY" ? .red : .secondary)
            }
        }
        .task { job = try? await model.service.job(order.id) }
    }
}

/// Money for a paid invoice, waiting for the vendor to choose where it goes.
private struct CollectRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    /// The system's web sign-in sheet, for an action that needs a recent sign-in.
    private func signInSheet(_ url: URL) async throws -> URL {
        try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "com.pmp.app",
                                                        preferredBrowserSession: .ephemeral)
    }
    let payout: Payout
    let collected: () async -> Void
    @State private var choosing = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(Format.money(payout.amount)).font(.headline)
                Spacer()
                Button("Collect") { choosing = true }.buttonStyle(.borderedProminent)
            }
            if let reason = payout.reason { Text(reason).font(.caption).foregroundStyle(.secondary) }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .sheet(isPresented: $choosing) {
            ReceivingAccountPicker(title: "Collect \(Format.money(payout.amount))") { methodId in
                do {
                    let _: Payout = try await model.withRecentSignIn(authenticate: signInSheet) {
                        try await model.service.collect(payout.id, methodId: methodId)
                    }
                    await collected()
                } catch {
                    self.error = AppModel.describe(error)
                }
            }
        }
    }
}

/// Picks one of the person's bank accounts that can receive money (or adds a test one in debug builds).
struct ReceivingAccountPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    /// The system's web sign-in sheet, for an action that needs a recent sign-in.
    private func signInSheet(_ url: URL) async throws -> URL {
        try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "com.pmp.app",
                                                        preferredBrowserSession: .ephemeral)
    }
    @Environment(\.dismiss) private var dismiss
    let title: String
    let chosen: (String) async -> Void

    @State private var accounts: [PaymentMethod] = []
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if accounts.isEmpty { Text("No bank account yet.").foregroundStyle(.secondary) }
                ForEach(accounts) { account in
                    Button(account.title) {
                        Task {
                            await chosen(account.id)
                            dismiss()
                        }
                    }
                }
                if model.config.testPayments {
                    Button("Add a test bank account") { Task { await addTestBank() } }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { await load() }
        }
    }

    private func load() async {
        do {
            accounts = try await model.service.paymentMethods().filter(\.canReceive)
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func addTestBank() async {
        do {
            let _: PaymentMethod = try await model.withRecentSignIn(authenticate: signInSheet) {
                try await model.service.addPaymentMethod(type: "ACH", providerToken: "fake_tok_bank")
            }
            await load()
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}
