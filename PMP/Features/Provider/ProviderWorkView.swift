import SwiftUI

/// A marketplace provider's work: whether the platform has verified them, going online for offers, and
/// their jobs from every organization (offers first).
struct ProviderWorkView: View {
    @Environment(AppModel.self) private var model
    @State private var jobs: Loadable<[ProviderJob]> = .loading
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
        }
        .task { await load() }
        // A notification about a job: open it, in its organization
        .onChange(of: model.route, initial: true) { _, route in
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

    private func load() async {
        await model.loadProvider()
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
                Toggle(isOn: Binding(get: { provider.available }, set: toggle)) {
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
