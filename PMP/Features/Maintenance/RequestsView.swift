import PhotosUI
import SwiftUI

/// What the person reported, newest first, and a way to report something new.
struct RequestsView: View {
    @Environment(AppModel.self) private var model
    @State private var requests: Loadable<[ServiceRequest]> = .loading
    @State private var reporting = false
    @State private var path: [ServiceRequest] = []

    var body: some View {
        NavigationStack(path: $path) {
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
                        NavigationLink(value: request) {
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
                    }
                    .refreshable { await load() }
                }
            }
            .navigationDestination(for: ServiceRequest.self) { RequestDetailView(request: $0) }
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
        // A notification about a repair: open it, as it is now
        .onChange(of: model.route, initial: true) { _, route in
            guard case .request(let id)? = route else { return }
            model.route = nil
            Task {
                await load()
                if let request = requests.value?.first(where: { $0.id == id }) {
                    path = [request]
                } else if let request = try? await model.service.request(id) {
                    path = [request]
                }
            }
        }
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
    @State private var picked: [PhotosPickerItem] = []
    @State private var photos: [Data] = []
    @State private var busy = false
    @State private var error: String?
    /// Set once the problem is reported: a photo that then fails is retried, not the report
    @State private var reported: ServiceRequest?
    @State private var photosSent = 0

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
                    PickedPhotos(photos: $photos)
                    let pickerTitle = photos.isEmpty ? "Add photos" : "Change photos"
                    PhotosPicker(selection: $picked, maxSelectionCount: 6, matching: .images) {
                        Label(pickerTitle, systemImage: "photo.on.rectangle")
                    }
                } header: {
                    Text("Photos")
                } footer: {
                    Text("A photo helps the vendor bring the right parts. Location and camera details are removed before sending.")
                }
                .onChange(of: picked) { _, items in
                    Task { photos = await PhotoPrep.load(items) }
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
                    Button(reported == nil ? "Send" : "Retry photos") { Task { await send() } }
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
            let request: ServiceRequest
            if let reported {
                request = reported
            } else {
                request = try await model.service.report(lease: lease, kind: kind, urgency: urgency,
                                                         title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                                         description: details.trimmingCharacters(in: .whitespacesAndNewlines))
                reported = request
            }
            while photosSent < photos.count {
                _ = try await model.service.addPhoto(photos[photosSent], toRequest: request.id,
                                                     name: PhotoPrep.fileName(photosSent))
                photosSent += 1
            }
            dismiss()
        } catch {
            self.error = reported == nil
                ? AppModel.describe(error)
                : "Your problem was reported, but \(photos.count - photosSent) photo(s) did not send: \(AppModel.describe(error))"
        }
    }
}

/// One request: what was reported, its photos, how it is going, and the rating once it is fixed.
struct RequestDetailView: View {
    @Environment(AppModel.self) private var model
    let request: ServiceRequest

    @State private var orders: [WorkOrder] = []
    @State private var photoRevision = 0
    @State private var error: String?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(request.title).font(.title3.bold())
                        Spacer()
                        StatusBadge(status: request.status)
                    }
                    Text("\(ProblemKind(rawValue: request.category)?.title ?? Format.label(request.category)) · \(Format.label(request.urgency))")
                        .foregroundStyle(.secondary)
                    if let description = request.description, !description.isEmpty { Text(description) }
                    Text(RequestsView.progress(request)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Photos") {
                RequestPhotos(requestId: request.id, revision: photoRevision)
                if request.status != "COMPLETED" && request.status != "CANCELLED" {
                    AddPhotosButton(requestId: request.id) { photoRevision += 1 }
                }
            }
            ForEach(orders.filter { $0.status == "COMPLETED" }) { order in
                Section("How did it go?") {
                    if let done = order.completedAt { LabeledContent("Fixed", value: Format.dateTime(done)) }
                    RateJob(workOrderId: order.id)
                }
            }
            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Repair")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable {
            photoRevision += 1
            await load()
        }
    }

    private func load() async {
        do {
            orders = try await model.service.workOrders(forRequest: request.id)
            error = nil
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

/// Stars for a finished job: shown once rated, otherwise asked for once.
struct RateJob: View {
    @Environment(AppModel.self) private var model
    let workOrderId: String

    @State private var rating: Loadable<Rating?> = .loading
    @State private var stars = 0
    @State private var comment = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        switch rating {
        case .loading:
            ProgressView().task { await load() }
        case .failed(let message):
            Text(message).foregroundStyle(.secondary)
        case .loaded(let existing?):
            StarsView(value: existing.stars)
            if let text = existing.comment { Text("“\(text)”").foregroundStyle(.secondary) }
        case .loaded(nil):
            StarsPicker(value: $stars)
            TextField("Anything to add? (optional)", text: $comment, axis: .vertical).lineLimit(1...4)
            Button(busy ? "Sending…" : "Rate the vendor") { Task { await send() } }
                .disabled(busy || stars == 0)
            if let error { Text(error).foregroundStyle(.red) }
        }
    }

    private func load() async {
        do {
            rating = .loaded(try await model.service.rating(workOrderId))
        } catch {
            rating = .failed(AppModel.describe(error))
        }
    }

    private func send() async {
        busy = true
        defer { busy = false }
        do {
            rating = .loaded(try await model.service.rate(workOrderId, stars: stars, comment: comment))
        } catch let failure as APIError where failure.code == "rating.exists" {
            await load()
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

struct StarsView: View {
    let value: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { n in
                Image(systemName: n <= value ? "star.fill" : "star").foregroundStyle(n <= value ? .yellow : .secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) of 5 stars")
    }
}

private struct StarsPicker: View {
    @Binding var value: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...5, id: \.self) { n in
                Button {
                    value = n
                } label: {
                    Image(systemName: n <= value ? "star.fill" : "star")
                        .font(.title2)
                        .foregroundStyle(n <= value ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(n) star\(n > 1 ? "s" : "")")
                .accessibilityAddTraits(n == value ? .isSelected : [])
            }
        }
    }
}
