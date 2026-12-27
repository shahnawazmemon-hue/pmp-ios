import CoreLocation
import MapKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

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
    @State private var assistant = false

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
        .task {
            await load()
            assistant = await model.service.assistantEnabled()
        }
        .sheet(isPresented: $declining) {
            DeclineSheet { reason in await run { try await model.service.decline(workOrderId, reason: reason) } }
        }
        .sheet(isPresented: $completing) {
            CompleteSheet(currency: job.value?.workOrder.quote?.currency ?? "USD",
                          read: invoiceReader, addPhoto: finishedPhotoAdder) { notes, invoice, currency in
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

    /// Reads an invoice onto this job; nil when there is no assistant.
    /// Adds a photo of the finished work to the request, where the manager and the tenant see it.
    private var finishedPhotoAdder: ((Data) async throws -> Void)? {
        guard let requestId = job.value?.request.id else { return nil }
        let service = model.service
        return { jpeg in
            _ = try await service.addPhoto(jpeg, toRequest: requestId, name: "finished-\(Int(Date().timeIntervalSince1970)).jpg")
        }
    }

    private var invoiceReader: ((Data, String, String) async throws -> InvoiceDraft)? {
        guard assistant else { return nil }
        let service = model.service
        let id = workOrderId
        return { data, type, name in try await service.readInvoice(data, contentType: type, name: name, workOrderId: id) }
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
    /// Reads an invoice (data, content type, file name); nil without an assistant.
    let read: ((Data, String, String) async throws -> InvoiceDraft)?
    /// Adds a photo of the finished work (JPEG); nil when it cannot be added.
    let addPhoto: ((Data) async throws -> Void)?
    let complete: (String, Decimal?, String) async -> Void
    @State private var notes = ""
    @State private var invoice: Decimal?
    @State private var photo: PhotosPickerItem?
    @State private var finished: [PhotosPickerItem] = []
    @State private var finishedCount = 0
    @State private var adding = false
    @State private var photoError: String?
    @State private var importing = false
    @State private var reading = false
    @State private var draft: InvoiceDraft?
    @State private var readError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("What you did") {
                    TextField("Notes for the manager", text: $notes, axis: .vertical).lineLimit(3...8)
                }
                if addPhoto != nil {
                    Section {
                        if adding {
                            HStack { ProgressView(); Text("Adding photos…").foregroundStyle(.secondary) }
                        } else {
                            // Worked out here: the picker's label is made outside the main actor
                            let prompt = finishedCount == 0 ? "Add photos of the finished work" : "Add more photos"
                            PhotosPicker(selection: $finished, maxSelectionCount: 4, matching: .images) {
                                Label(prompt, systemImage: "camera")
                            }
                        }
                        if finishedCount > 0 {
                            Label("\(finishedCount) photo\(finishedCount == 1 ? "" : "s") added", systemImage: "checkmark.circle")
                                .foregroundStyle(.green)
                        }
                        if let photoError { Text(photoError).font(.footnote).foregroundStyle(.red) }
                    } footer: {
                        Text("Show the same spot as the tenant's photos, fixed. The manager checks them before paying.")
                    }
                }
                Section {
                    TextField("Invoice amount", value: $invoice, format: .currency(code: currency))
                        .keyboardType(.decimalPad)
                    if read != nil {
                        if reading {
                            HStack { ProgressView(); Text("Reading the invoice…").foregroundStyle(.secondary) }
                        } else {
                            PhotosPicker(selection: $photo, matching: .images) {
                                Label("Read a photo of the invoice", systemImage: "doc.viewfinder")
                            }
                            Button { importing = true } label: { Label("Read an invoice PDF", systemImage: "doc.text") }
                        }
                    }
                    if let draft { InvoiceReading(draft: draft) }
                    if let readError { Text(readError).font(.footnote).foregroundStyle(.red) }
                } footer: {
                    Text(read == nil ? "The manager approves the invoice, then you are paid to your bank account."
                         : "The invoice is attached to the job for the manager. Check the amount before you send it.")
                }
            }
            .navigationTitle("Mark as done")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: finished) { _, items in
                guard !items.isEmpty, let addPhoto else { return }
                finished = []
                Task {
                    adding = true
                    photoError = nil
                    defer { adding = false }
                    for jpeg in await PhotoPrep.load(items) {
                        do {
                            try await addPhoto(jpeg)
                            finishedCount += 1
                        } catch {
                            photoError = AppModel.describe(error)
                        }
                    }
                }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                photo = nil
                Task {
                    guard let jpeg = await PhotoPrep.load([item]).first else { readError = "That photo could not be read"; return }
                    await readInvoice(jpeg, "image/jpeg", "invoice.jpg")
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
                guard case .success(let url) = result else { return }
                Task {
                    let open = url.startAccessingSecurityScopedResource()
                    defer { if open { url.stopAccessingSecurityScopedResource() } }
                    guard let data = try? Data(contentsOf: url) else { readError = "That file could not be opened"; return }
                    await readInvoice(data, "application/pdf", url.lastPathComponent)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        Task {
                            await complete(notes.trimmingCharacters(in: .whitespacesAndNewlines), invoice, currency)
                            dismiss()
                        }
                    }
                    .disabled(reading || adding)
                }
            }
        }
    }

    private func readInvoice(_ data: Data, _ type: String, _ name: String) async {
        guard let read else { return }
        reading = true
        readError = nil
        defer { reading = false }
        do {
            let found = try await read(data, type, name)
            draft = found
            if let total = found.total, total.currency == currency { invoice = total.amount }
            else if let total = found.total { readError = "The invoice is in \(total.currency), the job in \(currency): enter the amount yourself" }
        } catch {
            readError = AppModel.describe(error)
        }
    }
}

/// What the assistant read from the invoice, for the vendor to check against the paper.
struct InvoiceReading: View {
    let draft: InvoiceDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let total = draft.total {
                Text("Read: \(Format.money(total))\(draft.invoiceNumber.map { " · \($0)" } ?? "")").font(.subheadline.bold())
            } else {
                Text("No total found: enter the amount yourself").font(.subheadline.bold())
            }
            ForEach(Array(draft.lines.enumerated()), id: \.offset) { _, line in
                HStack {
                    Text(line.description)
                    Spacer()
                    if let amount = line.amount, let currency = draft.total?.currency {
                        Text(Format.money(amount, currency: currency)).monospacedDigit()
                    }
                }
                .font(.footnote)
            }
            ForEach(draft.notes, id: \.self) { note in
                Label(note, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            }
        }
    }
}
