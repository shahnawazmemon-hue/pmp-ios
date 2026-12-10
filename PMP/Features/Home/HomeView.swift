import SwiftUI

/// The leases the person is on. Most tenants have one, so it opens straight into it.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var leases: Loadable<[Lease]> = .loading

    var body: some View {
        NavigationStack {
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
                    .navigationDestination(for: Lease.self) { LeaseView(lease: $0) }
                    .refreshable { await load() }
                }
            }
            .navigationTitle("Home")
        }
        .task(id: model.organization?.orgId) { await load() }
    }

    private func load() async {
        do {
            leases = .loaded(try await model.service.myLeases())
        } catch {
            leases = .failed(AppModel.describe(error))
        }
    }
}
