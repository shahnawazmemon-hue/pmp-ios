import CoreLocation
import MapKit
import SwiftUI

/// One job: what was reported and where, and the next step: accept or decline an offer, check in
/// on site (the API accepts it only within 150 m of the property), complete with notes and an invoice.
struct JobView: View {
    @Environment(AppModel.self) private var model
    let workOrderId: String

    @State private var job: Loadable<Job> = .loading
    @State private var busy = false
    @State private var error: String?
    @State private var declining = false
    @State private var completing = false
    @State private var photoRevision = 0

    var body: some View {
        LoadableView(state: job, retry: load) { job in
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(job.request.title).font(.title3.bold())
                            Spacer()
                            StatusBadge(status: job.workOrder.status)
                        }
                        Text("\(Format.label(job.request.category)) · \(Format.label(job.request.urgency))")
                            .foregroundStyle(job.request.urgency == "EMERGENCY" ? .red : .secondary)
                        if let description = job.request.description { Text(description) }
                        if job.workOrder.status == "OFFERED", job.workOrder.autoOffered == true, let answerBy = job.workOrder.answerBy {
                            Label("Other nearby providers have this offer too. Accept by \(Format.dateTime(answerBy)): the first to accept gets the job.",
                                  systemImage: "timer")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(job.request.urgency == "EMERGENCY" ? .red : .orange)
                        }
                    }
                }
                if job.workOrder.status != "WITHDRAWN" {   // the job went to someone else: its photos are no longer shared
                    Section("Photos") {
                        RequestPhotos(requestId: job.request.id, revision: photoRevision)
                        if job.workOrder.status == "ACCEPTED" || job.workOrder.status == "IN_PROGRESS" {
                            AddPhotosButton(requestId: job.request.id) { photoRevision += 1 }
                        }
                    }
                }
                Section("Where") {
                    Text(job.place.line1 + (job.unit.map { ", unit \($0)" } ?? ""))
                    Text([job.place.city, job.place.region, job.place.postalCode].compactMap { $0 }.joined(separator: " "))
                        .foregroundStyle(.secondary)
                    Button("Directions", systemImage: "map") { openMaps(job) }
                }
                VendorVisitSection(workOrderId: job.workOrder.id, status: job.workOrder.status)
                if let quote = job.workOrder.quote {
                    Section("Quote") { Text(Format.money(quote)) }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
                Section { actions(job) }
            }
            .refreshable {
                photoRevision += 1
                await load()
            }
        }
        .navigationTitle("Job")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(isPresented: $declining) {
            DeclineSheet { reason in await run { try await model.service.decline(workOrderId, reason: reason) } }
        }
        .sheet(isPresented: $completing) {
            CompleteSheet(currency: job.value?.workOrder.quote?.currency ?? "USD") { notes, invoice, currency in
                await run { try await model.service.complete(workOrderId, notes: notes, invoice: invoice, currency: currency) }
            }
        }
    }

    @ViewBuilder
    private func actions(_ job: Job) -> some View {
        switch job.workOrder.status {
        case "OFFERED":
            Button("Accept the job") { Task { await run { try await model.service.accept(workOrderId) } } }
                .disabled(busy)
            Button("Decline", role: .destructive) { declining = true }
        case "ACCEPTED":
            Button {
                Task { await checkIn() }
            } label: {
                Label(busy ? "Finding your position…" : "Check in on site", systemImage: "location")
            }
            .disabled(busy)
        case "IN_PROGRESS":
            Button("Mark as done", systemImage: "checkmark.circle") { completing = true }
        case "COMPLETED":
            Label("Done \(Format.dateTime(job.workOrder.completedAt))", systemImage: "checkmark.seal")
            if let invoice = job.workOrder.invoice { LabeledContent("Invoiced", value: Format.money(invoice)) }
        case "LAPSED":
            Text("Not accepted in time: the job went to another vendor.").foregroundStyle(.secondary)
        case "WITHDRAWN":
            Text("Another provider accepted this job first. You don't need to do anything.").foregroundStyle(.secondary)
        default:
            Text(Format.label(job.workOrder.status)).foregroundStyle(.secondary)
        }
    }

    private func load() async {
        do {
            job = .loaded(try await model.service.job(workOrderId))
        } catch {
            job = .failed(AppModel.describe(error))
        }
    }

    private func run(_ action: () async throws -> WorkOrder) async {
        busy = true
        defer { busy = false }
        do {
            _ = try await action()
            error = nil
            await load()
        } catch let taken as APIError where taken.code == "work-order.taken" {
            error = nil
            await load()   // shows that someone else took it
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func checkIn() async {
        busy = true
        defer { busy = false }
        do {
            let here = try await CurrentLocation.once()
            _ = try await model.service.checkIn(workOrderId, latitude: here.coordinate.latitude,
                                                longitude: here.coordinate.longitude)
            error = nil
            await load()
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func openMaps(_ job: Job) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(
            latitude: job.place.latitude, longitude: job.place.longitude)))
        item.name = job.place.line1
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }
}

/// The phone's position, once, asking for permission the first time.
enum CurrentLocation {
    struct Denied: LocalizedError {
        var errorDescription: String? { "Location is off for PMP. Turn it on in Settings to check in." }
    }

    static func once() async throws -> CLLocation {
        let session = CLServiceSession(authorization: .whenInUse)
        defer { _ = session }   // keeps the permission session open until a position arrives
        for try await update in CLLocationUpdate.liveUpdates() {
            if update.authorizationDenied || update.authorizationDeniedGlobally { throw Denied() }
            if let location = update.location, location.horizontalAccuracy >= 0, location.horizontalAccuracy < 100 {
                return location
            }
        }
        throw Denied()
    }
}

private struct DeclineSheet: View {
    @Environment(\.dismiss) private var dismiss
    let decline: (String) async -> Void
    @State private var reason = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Why? (fully booked, too far, …)", text: $reason, axis: .vertical).lineLimit(2...5)
            }
            .navigationTitle("Decline the job")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Decline") {
                        Task {
                            await decline(reason.trimmingCharacters(in: .whitespacesAndNewlines))
                            dismiss()
                        }
                    }
                    .disabled(reason.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct CompleteSheet: View {
    @Environment(\.dismiss) private var dismiss
    let currency: String
    let complete: (String, Decimal?, String) async -> Void
    @State private var notes = ""
    @State private var invoice: Decimal?

    var body: some View {
        NavigationStack {
            Form {
                Section("What you did") {
                    TextField("Notes for the manager", text: $notes, axis: .vertical).lineLimit(3...8)
                }
                Section {
                    TextField("Invoice amount", value: $invoice, format: .currency(code: currency))
                        .keyboardType(.decimalPad)
                } footer: {
                    Text("The manager approves the invoice, then you are paid to your bank account.")
                }
            }
            .navigationTitle("Mark as done")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        Task {
                            await complete(notes.trimmingCharacters(in: .whitespacesAndNewlines), invoice, currency)
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}
