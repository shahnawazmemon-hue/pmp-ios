import AuthenticationServices
import SwiftUI

/// A marketplace provider's work: whether the platform has verified them, going online for offers, and
/// their jobs from every organization (offers first).
struct ProviderWorkView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var jobs: Loadable<[ProviderJob]> = .loading
    @State private var payouts: [ProviderPayout] = []
    @State private var earnings: [ProviderEarnings] = []
    @State private var payoutAccount: PaymentMethod?
    @State private var choosingAccount = false
    @State private var collecting: ProviderPayout?
    @State private var editing = false
    @State private var switching = false
    @State private var error: String?
    @State private var path: [ProviderJob] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let provider = model.provider {
                    Section { StatusCard(provider: provider, switching: switching, toggle: setOnline) }
                    if let error { Section { Text(error).foregroundStyle(.red) } }
                    if provider.status != "VERIFIED" { CertificatesSection() }
                }
                switch jobs {
                case .loading:
                    Section { ProgressView() }
                case .failed(let message):
                    Section { Text(message).foregroundStyle(.secondary) }
                case .loaded(let all):
                    let open = all.filter { ["OFFERED", "ACCEPTED", "IN_PROGRESS"].contains($0.workOrder.status) }
                    Section("To do") {
                        if open.isEmpty {
                            Text(model.provider?.available == true ? "No jobs right now. Offers near you appear here."
                                 : "Go online to get job offers near you.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(open) { job in NavigationLink(value: job) { ProviderJobRow(job: job) } }
                    }
                    if model.provider?.status == "VERIFIED" || !payouts.isEmpty {
                        Section {
                            LabeledContent("Paid to", value: payoutAccount?.title ?? "Not set up yet")
                            Button(payoutAccount == nil ? "Set up payouts to my bank" : "Change") { choosingAccount = true }
                        } header: {
                            Text("Payout account")
                        } footer: {
                            Text("Payments from every property manager go here. The platform keeps its fee (10% of each invoice).")
                        }
                    }
                    if !earnings.isEmpty {
                        Section {
                            ForEach(earnings, id: \.currency) { EarningsRows(year: $0) }
                        } header: {
                            Text("This year")
                        } footer: {
                            Text("Invoices paid, less the platform's 10% fee. On the way: approved, not yet in your bank.")
                        }
                    }
                    if !payouts.isEmpty {
                        Section("Money") {
                            ForEach(payouts) { item in
                                PayoutRow(item: item) { collecting = item }
                            }
                        }
                    }
                    if model.provider?.status == "VERIFIED" { CertificatesSection() }
                    let done = all.filter { !["OFFERED", "ACCEPTED", "IN_PROGRESS"].contains($0.workOrder.status) }
                    if !done.isEmpty {
                        Section("Earlier") {
                            ForEach(done) { job in NavigationLink(value: job) { ProviderJobRow(job: job) } }
                        }
                    }
                }
            }
            .refreshable { await load() }
            .navigationTitle("Work")
            .toolbar {
                ToolbarItem(placement: .primaryAction) { Button("Profile") { editing = true } }
            }
            .navigationDestination(for: ProviderJob.self) { job in
                JobView(workOrderId: job.workOrder.id)
                    .onAppear { model.workIn(job.orgId) }
                    .onDisappear { model.workIn(nil) }
            }
            .sheet(isPresented: $editing) { ProviderFormView(existing: model.provider) }
            // The account lives in the marketplace space, so it serves every organization
            .sheet(isPresented: $choosingAccount) {
                ReceivingAccountPicker(title: "Payouts go to", service: model.service(in: Marketplace.space)) { methodId in
                    do {
                        payoutAccount = try await model.withRecentSignIn(authenticate: signInSheet) {
                            try await model.service(in: Marketplace.space).setPayoutAccount(methodId)
                        }
                        error = nil
                    } catch {
                        self.error = AppModel.describe(error)
                    }
                }
            }
            // Money waiting because no account was set: collect it in the organization that owes it
            .sheet(item: $collecting) { item in
                ReceivingAccountPicker(title: "Collect \(Format.money(item.net))", service: model.service(in: Marketplace.space)) { methodId in
                    do {
                        let _: Payout = try await model.withRecentSignIn(authenticate: signInSheet) {
                            try await model.service(in: item.orgId).collect(item.payout.id, methodId: methodId)
                        }
                        error = nil
                        await load()
                    } catch {
                        self.error = AppModel.describe(error)
                    }
                }
            }
        }
        .task { await load() }
        // A notification about a job: open it, in its organization
        .onChange(of: model.route, initial: true) { _, route in
            if route == .marketplace {   // the platform reviewed the account: show where it stands now
                model.route = nil
                path = []
                Task { await load() }
                return
            }
            guard case .job(let id)? = route else { return }
            Task {
                await load()
                if case .loaded(let all) = jobs, let job = all.first(where: { $0.id == id }) {
                    model.route = nil
                    path = [job]
                }
            }
        }
    }

    private func signInSheet(_ url: URL) async throws -> URL {
        try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "com.pmp.app",
                                                        preferredBrowserSession: .ephemeral)
    }

    private func load() async {
        await model.loadProvider()
        payouts = (try? await model.service.marketplacePayouts()) ?? []
        earnings = (try? await model.service.marketplaceEarnings()) ?? []
        if model.provider != nil {
            payoutAccount = try? await model.service(in: Marketplace.space).payoutAccount()
        }
        do {
            jobs = .loaded(try await model.service.marketplaceJobs())
        } catch {
            jobs = .failed(AppModel.describe(error))
        }
    }

    private func setOnline(_ online: Bool) {
        switching = true
        Task {
            defer { switching = false }
            do {
                model.providerChanged(try await model.service.setOnline(online))
                error = nil
            } catch {
                self.error = AppModel.describe(error)
            }
        }
    }
}

private struct StatusCard: View {
    let provider: Provider
    let switching: Bool
    let toggle: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(provider.businessName).font(.headline)
                Spacer()
                StatusBadge(status: provider.status == "SUBMITTED" ? "IN_REVIEW" : provider.status)
            }
            switch provider.status {
            case "VERIFIED":
                Toggle(isOn: Binding(get: { provider.available }, set: { toggle($0) })) {
                    VStack(alignment: .leading) {
                        Text(provider.available ? "Online" : "Offline").font(.body.weight(.semibold))
                        Text(provider.available ? "You get job offers within \(Int(provider.serviceRadiusKm)) km."
                             : "Go online when you can take jobs.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(switching)
                .tint(.green)
            case "SUBMITTED":
                Text("We're checking your licence and insurance. You can go online once you're verified.")
                    .font(.callout).foregroundStyle(.secondary)
            case "REJECTED":
                Text(provider.reviewNote ?? "Your application was turned down.").font(.callout)
                Text("Change your profile and it goes back for review.").font(.caption).foregroundStyle(.secondary)
            case "SUSPENDED":
                Text(provider.reviewNote ?? "Your account is suspended.").font(.callout)
                Text("You get no new jobs until the platform verifies you again.").font(.caption).foregroundStyle(.secondary)
            default:
                EmptyView()
            }
            if let count = provider.ratingCount, count > 0, let rating = provider.rating {
                Label("\(rating.formatted()) from \(count) job\(count == 1 ? "" : "s")", systemImage: "star.fill")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ProviderJobRow: View {
    @Environment(AppModel.self) private var model
    let job: ProviderJob

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(job.workOrder.status == "OFFERED" ? "New offer" : "Job").font(.headline)
                if job.workOrder.status == "OFFERED", let answerBy = job.workOrder.answerBy {
                    Text("Answer by \(Format.dateTime(answerBy))").font(.caption).foregroundStyle(.orange)
                } else {
                    Text("Offered \(Format.dateTime(job.workOrder.offeredAt))").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            StatusBadge(status: job.workOrder.status)
        }
    }
}

/// One payout: the invoice, the platform's fee, and what reaches the provider.
private struct EarningsRows: View {
    let year: ProviderEarnings

    var body: some View {
        LabeledContent("Invoiced (\(year.jobsPaid) \(year.jobsPaid == 1 ? "job" : "jobs"))",
                       value: Format.money(Money(amount: year.invoiced, currency: year.currency)))
        LabeledContent("Platform fees", value: "−" + Format.money(Money(amount: year.fees, currency: year.currency)))
        LabeledContent("Received") {
            Text(Format.money(Money(amount: year.received, currency: year.currency))).bold()
        }
        if year.jobsWaiting > 0 {
            LabeledContent("On the way (\(year.jobsWaiting))", value: Format.money(Money(amount: year.waiting, currency: year.currency)))
        }
    }
}

private struct PayoutRow: View {
    let item: ProviderPayout
    let collect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.money(item.net)).font(.headline)
                Spacer()
                StatusBadge(status: item.payout.status)
            }
            if let fee = item.payout.platformFee {
                Text("Invoice \(Format.money(item.payout.amount)) less platform fee \(Format.money(fee))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(item.payout.paidAt.map { "Paid \(Format.dateTime($0))" } ?? "Since \(Format.dateTime(item.payout.createdAt))")
                .font(.caption).foregroundStyle(.secondary)
            if item.payout.status == "AWAITING_ACCOUNT" {
                Button("Collect", action: collect).buttonStyle(.borderedProminent)
            }
        }
    }
}
