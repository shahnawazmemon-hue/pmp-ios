import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// What the person reported, newest first, and a way to report something new. For a homeowner
/// ({@code house} set): every repair at the house, sent to a pro they choose.
struct RequestsView: View {
    @Environment(AppModel.self) private var model
    var house = false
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
                        Text(house ? "Something broken? Report it here, then choose a pro nearby to send it to."
                                   : "Something broken at home? Tell your property manager here.")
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
                                StatusBadge(status: request.shownStatus)
                            }
                            Text("\(ProblemKind(rawValue: request.category)?.title ?? Format.label(request.category)) · \(Format.label(request.urgency))")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text(Self.progress(request, house: house)).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                        }
                    }
                    .refreshable { await load() }
                }
            }
            .navigationDestination(for: ServiceRequest.self) { RequestDetailView(request: $0, house: house) }
            .navigationTitle("Repairs")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Report", systemImage: "plus") { reporting = true }
                }
            }
            .sheet(isPresented: $reporting, onDismiss: { Task { await load() } }) {
                ReportView(house: house)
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

    static func progress(_ request: ServiceRequest, house: Bool = false) -> String {
        if house {
            switch request.shownStatus {
            case "OPEN": return "Reported \(Format.dateTime(request.createdAt)). Choose a pro to send it to."
            case "ASSIGNED": return "A pro is on it."
            case "COMPLETED": return "Fixed."
            default: break
            }
        }
        return switch request.shownStatus {
        case "WAITING_FOR_APPROVAL": "Reported \(Format.dateTime(request.createdAt)). Your property manager is reviewing it."
        case "TURNED_DOWN": "Your property manager turned this down."
        case "OPEN": "Reported \(Format.dateTime(request.createdAt)). A vendor will be sent by \(Format.dateTime(request.dispatchDueAt))."
        case "ASSIGNED": "A vendor is on it."
        case "COMPLETED": "Fixed."
        default: "Reported \(Format.dateTime(request.createdAt))."
        }
    }

    private func load() async {
        do {
            if house {
                requests = .loaded(try await model.service.houseRequests())
            } else {
                requests = .loaded(try await model.service.myRequests())
            }
        } catch {
            requests = .failed(AppModel.describe(error))
        }
    }
}

/// A new problem, on one of the person's active leases, or (for a homeowner) at their house.
struct ReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var house = false
    @State private var houseId: String?

    @State private var leases: [Lease] = []
    @State private var leaseId: String?
    @State private var kind: ProblemKind = .PLUMBING
    @State private var urgency: Urgency = .ROUTINE
    @State private var title = ""
    @State private var details = ""
    @State private var picked: [PhotosPickerItem] = []
    @State private var photos: [Data] = []
    @State private var video: VideoClip?
    @State private var preparing = false
    @State private var busy = false
    @State private var error: String?
    /// Set once the problem is reported: a photo that then fails is retried, not the report
    @State private var reported: ServiceRequest?
    @State private var photosSent = 0
    @State private var videoSent = false
    @State private var advice: FirstAidAdvice?
    @State private var asking = false
    @State private var canHear = false
    @State private var recorder = VoiceRecorder()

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
                if canHear, ready, reported == nil {
                    VoiceNoteSection(recorder: recorder, leaseId: house ? nil : leaseId, propertyId: house ? houseId : nil) { fill($0) }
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
                    Button(asking ? "Thinking…" : "What can I try first?", systemImage: "lightbulb") { Task { await quickHelp() } }
                        .disabled(asking || !ready || title.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let advice {
                        if advice.danger {
                            Label(advice.dangerAdvice ?? "Get everyone out and call 911.", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                        }
                        ForEach(Array(advice.steps.enumerated()), id: \.offset) { i, step in
                            Text("\(i + 1). \(step)").font(.subheadline)
                        }
                        if advice.oftenFixedWithoutVisit {
                            Button("That fixed it", systemImage: "checkmark.circle") { dismiss() }
                        }
                    }
                } footer: {
                    Text("Safe things to try now. You can still report it.")
                }
                Section {
                    PickedPhotos(photos: $photos)
                    if let video {
                        PickedVideo(clip: video) { self.video = nil }
                    }
                    if preparing {
                        HStack { ProgressView(); Text("Getting your photos ready…").foregroundStyle(.secondary) }
                    }
                    let pickerTitle = hasMedia ? "Change photos or video" : "Add photos or a video"
                    PhotosPicker(selection: $picked, maxSelectionCount: 6, matching: .any(of: [.images, .videos])) {
                        Label(pickerTitle, systemImage: "camera")
                    }
                } header: {
                    Text("Photos or a video (required)")
                } footer: {
                    Text("Show the problem up close and the area around it. A video of up to a minute helps with leaks and noises. Location and camera details are removed from photos before sending.")
                }
                .onChange(of: picked) { _, items in
                    Task { await prepare(items) }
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
                        .disabled(busy || preparing || !hasMedia || !ready
                                  || title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .task {
                await loadLeases()
                canHear = await model.service.voiceEnabled()
            }
            .onDisappear { recorder.cancel() }
        }
    }

    private var hasMedia: Bool { !photos.isEmpty || video != nil }
    private var ready: Bool { house ? houseId != nil : leaseId != nil }

    private func fill(_ draft: VoiceDraft) {
        title = draft.title
        details = draft.description
        if let k = ProblemKind(rawValue: draft.trade) { kind = k }
        if let u = Urgency(rawValue: draft.urgency) { urgency = u }
    }

    private func quickHelp() async {
        asking = true
        defer { asking = false }
        do {
            let text = title + "\n" + details
            let a: FirstAidAdvice
            if house, let houseId {
                a = try await model.service.firstAid(propertyId: houseId, description: text)
            } else if let leaseId {
                a = try await model.service.firstAid(leaseId: leaseId, description: text)
            } else {
                return
            }
            advice = a
            if let k = ProblemKind(rawValue: a.trade) { kind = k }
            if let u = Urgency(rawValue: a.urgency) { urgency = u }
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    /// Photos become plain JPEGs; a video stays a file, with a few frames taken from it. One video at most.
    private func prepare(_ items: [PhotosPickerItem]) async {
        preparing = true
        defer { preparing = false }
        var images: [PhotosPickerItem] = []
        var clip: VideoClip?
        for item in items {
            if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                guard clip == nil, let movie = try? await item.loadTransferable(type: PickedMovie.self) else { continue }
                clip = await VideoClip.prepare(movie.url)
            } else {
                images.append(item)
            }
        }
        if let clip, clip.seconds > VideoClip.maxSeconds {
            error = "That video is \(Int(clip.seconds)) seconds long; please trim it to a minute or less."
            video = nil
        } else {
            video = clip
            if clip != nil || !images.isEmpty { error = nil }
        }
        photos = await PhotoPrep.load(images)
    }

    private func loadLeases() async {
        if house {
            do {
                houseId = try await model.service.home(inOrganization: true).homeowner?.houseId
                if houseId == nil { error = "Add your house on the web first (Home → Add my house)." }
            } catch {
                self.error = AppModel.describe(error)
            }
            return
        }
        do {
            leases = try await model.service.myLeases().filter { $0.status == "ACTIVE" }
            leaseId = leaseId ?? leases.first?.id
            if leases.isEmpty { error = "You can report problems once your lease is active." }
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func send() async {
        let lease = leases.first(where: { $0.id == leaseId })
        guard lease != nil || (house && houseId != nil) else { return }
        busy = true
        defer { busy = false }
        do {
            let request: ServiceRequest
            if let reported {
                request = reported
            } else {
                let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
                let d = details.trimmingCharacters(in: .whitespacesAndNewlines)
                if let lease {
                    request = try await model.service.report(lease: lease, kind: kind, urgency: urgency, title: t, description: d)
                } else {
                    request = try await model.service.reportAtHouse(houseId!, kind: kind, urgency: urgency, title: t, description: d)
                }
                reported = request
            }
            // The video's frames go as photos: the assistant and the manager read pictures
            let all = photos + (video?.frames ?? [])
            while photosSent < all.count {
                _ = try await model.service.addPhoto(all[photosSent], toRequest: request.id,
                                                     name: PhotoPrep.fileName(photosSent))
                photosSent += 1
            }
            if let video, !videoSent {
                _ = try await model.service.addFile(video.url, toRequest: request.id, kind: "VIDEO",
                                                    contentType: video.contentType, name: video.fileName)
                videoSent = true
                try? FileManager.default.removeItem(at: video.url)
            }
            // The assistant reads them once they pass the virus check; the request page shows what it found
            let service = model.service
            let id = request.id
            Task { _ = try? await service.assessWhenReady(id) }
            dismiss()
        } catch {
            self.error = reported == nil
                ? AppModel.describe(error)
                : "Your problem was reported, but some pictures did not send: \(AppModel.describe(error))"
        }
    }
}

/// One request: what was reported, its photos, how it is going, and the rating once it is fixed.
struct RequestDetailView: View {
    @Environment(AppModel.self) private var model
    private let opened: ServiceRequest
    private let house: Bool

    @State private var orders: [WorkOrder] = []
    @State private var photoRevision = 0
    @State private var error: String?
    /// A homeowner's repair changes here (sent, taken back, fixed), so it is read again
    @State private var latest: ServiceRequest?
    @State private var loaded = false
    @State private var analysis: RepairAnalysis?

    private var request: ServiceRequest { latest ?? opened }

    init(request: ServiceRequest, house: Bool = false) {
        opened = request
        self.house = house
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(request.title).font(.title3.bold())
                        Spacer()
                        StatusBadge(status: request.shownStatus)
                    }
                    Text("\(ProblemKind(rawValue: request.category)?.title ?? Format.label(request.category)) · \(Format.label(request.urgency))")
                        .foregroundStyle(.secondary)
                    if let description = request.description, !description.isEmpty { Text(description) }
                    Text(RequestsView.progress(request, house: house)).font(.caption).foregroundStyle(.secondary)
                }
            }
            if request.shownStatus == "TURNED_DOWN" {
                Section("Why it was turned down") {
                    Text(request.decisionNote ?? "Your property manager didn't give a reason. Ask them in Messages.")
                }
            }
            // Once a provider has the job: the visit, the provider on the way, messages
            if let active = orders.first(where: { ["ACCEPTED", "IN_PROGRESS", "COMPLETED"].contains($0.status) }) {
                FollowRepairSection(workOrderId: active.id)
            }
            if house && loaded && request.status == "OPEN" {
                ProsSection(request: request) { Task { await load() } }
            }
            if house && loaded && TakeBackSection.offers(orders) {
                TakeBackSection(requestId: request.id, accepted: orders.contains { $0.status == "ACCEPTED" }) { Task { await load() } }
            }
            if let analysis { RepairAnalysisSection(analysis: analysis) }
            AssessmentSection(requestId: request.id, revision: photoRevision)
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
            TimelineSection(requestId: request.id, revision: photoRevision)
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
            orders = try await model.service.workOrders(forRequest: opened.id)
            if house { latest = try await model.service.repair(opened.id) }
            loaded = true
            if house && request.status == "COMPLETED" { analysis = try? await model.service.repairAnalysis(opened.id) }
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

/// A homeowner decides who comes: one of their own pros, one from the open market, or whoever nearby accepts first.
/// Nobody is contacted until they choose.
struct ProsSection: View {
    @Environment(AppModel.self) private var model
    let request: ServiceRequest
    let changed: () -> Void

    @State private var mine: Loadable<[MyPro]> = .loading
    @State private var market: Loadable<[HousePro]> = .loading
    @State private var busy: String?
    @State private var nobodyNearby = false
    @State private var confirmFixed = false
    @State private var error: String?

    var body: some View {
        Section {
            switch mine {
            case .loading:
                ProgressView().task { await load() }
            case .failed(let message):
                Text(message).foregroundStyle(.secondary)
            case .loaded(let list) where list.isEmpty:
                Text("None of yours does this yet. Pick one below, or add people you know on the web.").foregroundStyle(.secondary)
            case .loaded(let list):
                ForEach(list) { pro in
                    row(pro.name, Self.facts(pro, today: Format.today())) {
                        if pro.userSubject != nil {
                            sendButton(pro.id, disabled: pro.expired(on: Format.today())) {
                                try await model.service.sendJob(request.id, toVendor: pro.id)
                            }
                        } else if let phone = pro.phone, let url = Self.call(phone) {
                            Link("Call", destination: url).buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                }
            }
        } header: {
            Text("My pros")
        } footer: {
            Text("Nobody is contacted until you choose.")
        }

        Section {
            switch market {
            case .loading:
                ProgressView()
            case .failed(let message):
                Text(message).foregroundStyle(.secondary)
            case .loaded where nearby.isEmpty:
                Text("No other verified pros for this near you right now.").foregroundStyle(.secondary)
            case .loaded:
                ForEach(nearby) { pro in
                    row(pro.businessName, Self.facts(pro)) {
                        sendButton(pro.id, disabled: false) { try await model.service.sendJob(request.id, to: pro) }
                    }
                }
            }
            Button(busy == "everyone" ? "Asking…" : "Offer it to everyone nearby") {
                Task {
                    await act("everyone") {
                        nobodyNearby = try await model.service.offerNearby(request.id) == 0
                    }
                }
            }
            .disabled(busy != nil)
            if nobodyNearby {
                Text("Nobody nearby can be asked right now. Try again later, or choose someone above.").font(.caption).foregroundStyle(.orange)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        } header: {
            Text("Open market")
        } footer: {
            Text("Verified pros who work near your house. If you offer it to everyone, your own pros are asked first and the first to accept gets it. You pay their bill afterwards.")
        }

        Section {
            Button("It's fixed already") { confirmFixed = true }
                .disabled(busy != nil)
                .confirmationDialog("Mark this repair as fixed?", isPresented: $confirmFixed, titleVisibility: .visible) {
                    Button("It's fixed") { Task { await act("fixed") { try await model.service.closeRepair(request.id) } } }
                }
        }
    }

    /// The open market without those already among their own.
    private var nearby: [HousePro] {
        guard case .loaded(let list) = market else { return [] }
        guard case .loaded(let own) = mine else { return list }
        return Self.others(list, than: own)
    }

    static func others(_ market: [HousePro], than own: [MyPro]) -> [HousePro] {
        let ids = Set(own.map(\.id))
        return market.filter { pro in pro.vendorId.map { !ids.contains($0) } ?? true }
    }

    private func row(_ name: String, _ facts: String, @ViewBuilder action: () -> some View) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline)
                Text(facts).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            action()
        }
    }

    private func sendButton(_ id: String, disabled: Bool, send: @escaping () async throws -> Void) -> some View {
        Button(busy == id ? "Sending…" : "Send") { Task { await act(id, send) } }
            .buttonStyle(.borderedProminent).controlSize(.small)
            .disabled(disabled || busy != nil)
    }

    static func facts(_ pro: HousePro) -> String {
        var parts = [String(format: "%.1f km", pro.distanceKm)]
        if let rating = pro.rating, pro.ratingCount > 0 { parts.append("★ \(rating) (\(pro.ratingCount))") }
        if pro.licensed { parts.append("Licensed") }
        if pro.insured { parts.append("Insured") }
        return parts.joined(separator: " · ")
    }

    static func facts(_ pro: MyPro, today: String) -> String {
        var parts: [String] = []
        if let rating = pro.rating, pro.ratingCount > 0 { parts.append("★ \(rating) (\(pro.ratingCount))") }
        if pro.expired(on: today) {
            parts.append("Licence or insurance has run out")
        } else if pro.licenseExpiresOn == nil {
            parts.append("Licence and insurance not on file")
        }
        if pro.userSubject == nil { parts.append(pro.phone ?? "You contact them") }
        return parts.joined(separator: " · ")
    }

    static func call(_ phone: String) -> URL? {
        let digits = phone.filter { $0.isNumber || $0 == "+" }
        return digits.isEmpty ? nil : URL(string: "tel:\(digits)")
    }

    private func load() async {
        do { market = .loaded(try await model.service.housePros(trade: request.category)) } catch { market = .failed(AppModel.describe(error)) }
        do { mine = .loaded(try await model.service.myPros(trade: request.category)) } catch { mine = .failed(AppModel.describe(error)) }
    }

    private func act(_ what: String, _ work: () async throws -> Void) async {
        busy = what
        nobodyNearby = false
        defer { busy = nil }
        do {
            try await work()
            error = nil
            if !nobodyNearby { changed() }
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

/// Takes the job back from a pro who doesn't answer or didn't come. Not once they have started.
struct TakeBackSection: View {
    @Environment(AppModel.self) private var model
    let requestId: String
    let accepted: Bool
    let changed: () -> Void

    @State private var asking = false
    @State private var reason = ""
    @State private var busy = false
    @State private var error: String?

    static func offers(_ orders: [WorkOrder]) -> Bool {
        let started = orders.contains { $0.status == "IN_PROGRESS" || $0.status == "COMPLETED" }
        return !started && orders.contains { $0.status == "OFFERED" || $0.status == "ACCEPTED" }
    }

    var body: some View {
        Section {
            Button(busy ? "Taking it back…" : "Take it back and choose someone else") { asking = true }
                .disabled(busy)
                .alert("Take the job back?", isPresented: $asking) {
                    TextField("Why? (they didn't answer)", text: $reason)
                    Button("Take it back") { Task { await takeBack() } }
                    Button("Keep it", role: .cancel) {}
                }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        } footer: {
            Text(accepted ? "If they didn't come, or you changed your mind." : "Nobody has accepted yet.")
        }
    }

    private func takeBack() async {
        busy = true
        defer { busy = false }
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await model.service.takeBack(requestId, reason: why.isEmpty ? "The homeowner took it back" : String(why.prefix(500)))
            changed()
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}
