import SwiftUI

/// What the person reported, newest first, and a way to report something new.
struct RequestsView: View {
    @Environment(AppModel.self) private var model
    @State private var requests: Loadable<[ServiceRequest]> = .loading
    @State private var reporting = false

    var body: some View {
        NavigationStack {
            LoadableView(state: requests, retry: load) { list in
                if list.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing reported", systemImage: "wrench.and.screwdriver")
                    } description: {
                        Text("Something broken at home? Tell your property manager here.")
                    } actions: {
                        Button("Report a problem") { reporting = true }.buttonStyle(.borderedProminent)
                    }
                } else {
                    List(list) { request in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(request.title).font(.headline)
                                Spacer()
                                StatusBadge(status: request.status)
                            }
                            Text("\(ProblemKind(rawValue: request.category)?.title ?? Format.label(request.category)) · \(Format.label(request.urgency))")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text(Self.progress(request)).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                    .refreshable { await load() }
                }
            }
            .navigationTitle("Repairs")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Report", systemImage: "plus") { reporting = true }
                }
            }
            .sheet(isPresented: $reporting, onDismiss: { Task { await load() } }) {
                ReportView()
            }
        }
        .task(id: model.organization?.orgId) { await load() }
    }

    static func progress(_ request: ServiceRequest) -> String {
        switch request.status {
        case "OPEN": "Reported \(Format.dateTime(request.createdAt)). A vendor will be sent by \(Format.dateTime(request.dispatchDueAt))."
        case "ASSIGNED": "A vendor is on it."
        case "COMPLETED": "Fixed."
        default: "Reported \(Format.dateTime(request.createdAt))."
        }
    }

    private func load() async {
        do {
            requests = .loaded(try await model.service.myRequests())
        } catch {
            requests = .failed(AppModel.describe(error))
        }
    }
}

/// A new problem, on one of the person's active leases.
struct ReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var leases: [Lease] = []
    @State private var leaseId: String?
    @State private var kind: ProblemKind = .PLUMBING
    @State private var urgency: Urgency = .ROUTINE
    @State private var title = ""
    @State private var details = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if leases.count > 1 {
                    Picker("Home", selection: $leaseId) {
                        ForEach(leases) { lease in
                            Text("\(Format.money(lease.monthlyRent)) · from \(Format.day(lease.startDate))").tag(Optional(lease.id))
                        }
                    }
                }
                Section("What is wrong") {
                    Picker("Kind", selection: $kind) {
                        ForEach(ProblemKind.allCases) { Text($0.title).tag($0) }
                    }
                    TextField("In a few words", text: $title)
                    TextField("Details (where, since when)", text: $details, axis: .vertical)
                        .lineLimit(3...8)
                }
                Section {
                    Picker("How soon", selection: $urgency) {
                        ForEach(Urgency.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("How soon")
                } footer: {
                    if urgency == .EMERGENCY {
                        Text("If anyone is in danger, call 911 first.")
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Report a problem")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { Task { await send() } }
                        .disabled(busy || leaseId == nil || title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .task { await loadLeases() }
        }
    }

    private func loadLeases() async {
        do {
            leases = try await model.service.myLeases().filter { $0.status == "ACTIVE" }
            leaseId = leaseId ?? leases.first?.id
            if leases.isEmpty { error = "You can report problems once your lease is active." }
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func send() async {
        guard let lease = leases.first(where: { $0.id == leaseId }) else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await model.service.report(lease: lease, kind: kind, urgency: urgency,
                                               title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                               description: details.trimmingCharacters(in: .whitespacesAndNewlines))
            dismiss()
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}
