import CoreLocation
import SwiftUI

/// The provider's side of a job they took: offer visit times, set off (sharing where they are until they
/// check in), and write to the tenant.
struct VendorVisitSection: View {
    @Environment(AppModel.self) private var model
    let workOrderId: String
    let status: String

    @State private var tracking: Tracking?
    @State private var slots: [VisitSlot] = []
    @State private var offering = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Section("Visit") {
            if status == "ACCEPTED" {
                if let tracking, tracking.visitStartsAt != nil {
                    LabeledContent("Booked for", value: VisitFormat.window(tracking.visitStartsAt, tracking.visitEndsAt))
                } else if !slots.isEmpty {
                    Text("Waiting for the tenant to pick one of:").font(.caption).foregroundStyle(.secondary)
                    ForEach(slots) { slot in Text(VisitFormat.window(slot.startsAt, slot.endsAt)) }
                }
                Button(slots.isEmpty ? "Offer times to visit" : "Offer other times", systemImage: "calendar.badge.plus") {
                    offering = true
                }
                if sharing || tracking?.onTheWayAt != nil {
                    Label(sharing ? "Sharing your location until you check in, also with the app closed"
                                  : "On the way, but not sharing your location",
                          systemImage: "location.fill")
                        .foregroundStyle(sharing ? .green : .orange)
                    if let live = model.trips.tracking ?? tracking, let eta = live.etaMinutes {
                        Text(VisitFormat.eta(minutes: eta, km: live.distanceKm, byRoad: live.etaByRoad ?? false)).font(.caption)
                    }
                    if let problem = model.trips.problem { Text(problem).font(.caption).foregroundStyle(.red) }
                    if sharing {
                        Button("Stop sharing my location", systemImage: "location.slash", role: .destructive) {
                            model.trips.stop()
                        }
                    } else {
                        Button("Share my location again", systemImage: "location") { startSharing() }
                    }
                }
                if tracking?.onTheWayAt == nil {
                    Button {
                        Task { await setOff() }
                    } label: {
                        Label(busy ? "Finding your position…" : "On my way", systemImage: "car.fill")
                    }
                    .disabled(busy)
                }
            }
            if ["ACCEPTED", "IN_PROGRESS", "COMPLETED"].contains(status) {
                NavigationLink {
                    ChatView(workOrderId: workOrderId, title: "Tenant")
                } label: {
                    Label("Messages", systemImage: "bubble.left.and.bubble.right")
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .task(id: status) { await load() }
        .sheet(isPresented: $offering) {
            OfferTimesSheet { times in
                do {
                    slots = try await model.service.proposeSlots(workOrderId, times)
                    tracking = try? await model.service.tracking(workOrderId)
                    error = nil
                } catch {
                    self.error = AppModel.describe(error)
                }
            }
        }
    }

    private var sharing: Bool { model.trips.isSharing(workOrderId) }

    private func load() async {
        tracking = try? await model.service.tracking(workOrderId)
        slots = (try? await model.service.slots(workOrderId)) ?? []
        // Checked in or the job moved on: nothing to share any more
        if status != "ACCEPTED" && model.trips.trip?.workOrderId == workOrderId { model.trips.stop() }
    }

    /// From now until check-in, in the background too.
    private func startSharing() {
        let service = model.service
        let job = workOrderId
        model.trips.start(orgId: model.api.orgId, workOrderId: job) { location in
            try await service.reportPosition(job, latitude: location.coordinate.latitude,
                                             longitude: location.coordinate.longitude,
                                             accuracy: location.horizontalAccuracy)
        }
    }

    private func setOff() async {
        busy = true
        defer { busy = false }
        do {
            let here = try await CurrentLocation.once()
            tracking = try await model.service.onTheWay(workOrderId, latitude: here.coordinate.latitude,
                                                        longitude: here.coordinate.longitude,
                                                        accuracy: here.horizontalAccuracy)
            startSharing()
            error = nil
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

/// Up to three times the provider can come; each a start and how long.
struct OfferTimesSheet: View {
    @Environment(\.dismiss) private var dismiss
    let offer: ([(start: Date, end: Date)]) async -> Void

    @State private var starts: [Date] = OfferTimesSheet.suggestions()
    @State private var count = 2
    @State private var hours = 2
    @State private var sending = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper("\(count) time\(count == 1 ? "" : "s")", value: $count, in: 1...3)
                    Stepper("\(hours) hour window", value: $hours, in: 1...8)
                } footer: {
                    Text("The tenant picks one. Each is a window when you could arrive.")
                }
                ForEach(0..<count, id: \.self) { i in
                    DatePicker("Option \(i + 1)", selection: $starts[i], in: Date.now.addingTimeInterval(1800)...,
                               displayedComponents: [.date, .hourAndMinute])
                }
            }
            .navigationTitle("Offer times")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        sending = true
                        Task {
                            await offer(starts.prefix(count).map { (start: $0, end: $0.addingTimeInterval(Double(hours) * 3600)) })
                            sending = false
                            dismiss()
                        }
                    }
                    .disabled(sending)
                }
            }
        }
    }

    /// Tomorrow at 9 and 1, and the day after at 9.
    static func suggestions(now: Date = .now, calendar: Calendar = .current) -> [Date] {
        let tomorrow = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: now) ?? now)
        let at = { (day: Date, hour: Int) in calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day }
        let dayAfter = calendar.date(byAdding: .day, value: 1, to: tomorrow) ?? tomorrow
        return [at(tomorrow, 9), at(tomorrow, 13), at(dayAfter, 9)]
    }
}
