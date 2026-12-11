import SwiftUI

/// The leases the person is on. Most tenants have one, so it opens straight into it.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var leases: Loadable<[Lease]> = .loading
    @State private var path: [Lease] = []

    var body: some View {
        NavigationStack(path: $path) {
            LoadableView(state: leases, retry: load) { leases in
                let current = leases.filter { $0.status == "ACTIVE" }
                if current.count == 1, let only = current.first {
                    LeaseView(lease: only)
                } else if leases.isEmpty {
                    ContentUnavailableView("No lease yet", systemImage: "doc.text",
                                           description: Text("Your lease shows here once your property manager signs it."))
                } else {
                    List(leases) { lease in
                        NavigationLink(value: lease) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(Format.money(lease.monthlyRent)).font(.headline)
                                    Text("a month").foregroundStyle(.secondary)
                                    Spacer()
                                    StatusBadge(status: lease.status)
                                }
                                Text("\(Format.day(lease.startDate)) – \(Format.day(lease.endedOn ?? lease.endDate))")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .refreshable { await load() }
                }
            }
            .navigationDestination(for: Lease.self) { LeaseView(lease: $0) }
            .navigationTitle("Home")
        }
        .task(id: model.organization?.orgId) { await load() }
        // A notification about a lease (a charge, the balance): show it, with fresh numbers
        .onChange(of: model.route, initial: true) { _, route in
            guard case .lease(let id)? = route else { return }
            model.route = nil
            Task {
                path = []
                leases = .loading      // LeaseView reloads its balance and charges when it appears again
                await load()
                let current = leases.value?.filter { $0.status == "ACTIVE" } ?? []
                if current.count == 1, current.first?.id == id { return }   // already the home screen
                if let lease = leases.value?.first(where: { $0.id == id }) {
                    path = [lease]
                } else if let lease = try? await model.service.lease(id) {
                    path = [lease]
                }
            }
        }
    }

    private func load() async {
        do {
            leases = .loaded(try await model.service.myLeases())
        } catch {
            leases = .failed(AppModel.describe(error))
        }
    }
}
