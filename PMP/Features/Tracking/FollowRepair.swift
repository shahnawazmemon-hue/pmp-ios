import MapKit
import SwiftUI

/// The tenant's view of a job someone has taken: pick a visit time, follow the provider on the way, and
/// write to them.
struct FollowRepairSection: View {
    @Environment(AppModel.self) private var model
    let workOrderId: String

    @State private var tracking: Tracking?
    @State private var slots: [VisitSlot] = []
    @State private var choosing = false
    @State private var error: String?

    var body: some View {
        Group {
            if let tracking {
                if tracking.following {
                    Section("On the way") { OnTheWayMap(tracking: tracking) }
                }
                Section("Visit") {
                    if tracking.visitStartsAt != nil {
                        LabeledContent("Booked for", value: VisitFormat.window(tracking.visitStartsAt, tracking.visitEndsAt))
                    } else if tracking.status == "ACCEPTED" && !slots.isEmpty {
                        Text("Choose when they can come").font(.subheadline.weight(.semibold))
                        ForEach(slots) { slot in
                            Button(VisitFormat.window(slot.startsAt, slot.endsAt)) { Task { await choose(slot) } }
                                .disabled(choosing)
                        }
                    } else if tracking.status == "ACCEPTED" {
                        Text("The provider will offer times to visit.").foregroundStyle(.secondary)
                    }
                    if let arrived = tracking.arrivedAt {
                        LabeledContent("Arrived", value: Format.dateTime(arrived))
                    }
                    NavigationLink {
                        ChatView(workOrderId: workOrderId, title: "Your provider")
                    } label: {
                        Label("Messages", systemImage: "bubble.left.and.bubble.right")
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
        }
        // Refreshed while the screen is open: often while the provider is on the way
        .task(id: workOrderId) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(tracking?.following == true ? 10 : 60))
            }
        }
    }

    private func load() async {
        do {
            tracking = try await model.service.tracking(workOrderId)
            if tracking?.visitStartsAt == nil { slots = (try? await model.service.slots(workOrderId)) ?? [] }
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func choose(_ slot: VisitSlot) async {
        choosing = true
        defer { choosing = false }
        do {
            tracking = try await model.service.chooseSlot(workOrderId, slotId: slot.id)
            error = nil
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

/// The provider and the home on a map, with how far and roughly how long.
struct OnTheWayMap: View {
    let tracking: Tracking

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let lat = tracking.latitude, let lng = tracking.longitude {
                let provider = CLLocationCoordinate2D(latitude: lat, longitude: lng)
                let home = CLLocationCoordinate2D(latitude: tracking.propertyLatitude, longitude: tracking.propertyLongitude)
                Map(initialPosition: .automatic) {
                    Marker("Provider", systemImage: "wrench.and.screwdriver.fill", coordinate: provider).tint(.blue)
                    Marker("Home", systemImage: "house.fill", coordinate: home).tint(Theme.accent)
                }
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .id("\(lat),\(lng)")   // re-frames both pins as the provider moves
            }
            HStack {
                if let eta = tracking.etaMinutes {
                    Label("About \(eta) min away", systemImage: "car.fill").font(.headline)
                }
                Spacer()
                if let km = tracking.distanceKm {
                    Text(km.formatted(.number.precision(.fractionLength(1))) + " km").foregroundStyle(.secondary)
                }
            }
            if let at = tracking.positionAt {
                Text("Updated \(Format.dateTime(at))").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// What has happened to the request, oldest first.
struct TimelineSection: View {
    @Environment(AppModel.self) private var model
    let requestId: String
    let revision: Int
    @State private var entries: [TimelineEntry] = []

    var body: some View {
        Section("Timeline") {
            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: Self.icon(entry.kind))
                        .foregroundStyle(index == entries.count - 1 ? Theme.accent : .secondary)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.text)
                        Text(Format.dateTime(entry.at)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task(id: revision) { entries = (try? await model.service.timeline(ofRequest: requestId)) ?? entries }
    }

    static func icon(_ kind: String) -> String {
        switch kind {
        case "REPORTED": "square.and.pencil"
        case "ASSESSED": "sparkles"
        case "APPROVED": "checkmark.seal"
        case "TURNED_DOWN", "CANCELLED": "xmark.circle"
        case "OFFERED": "antenna.radiowaves.left.and.right"
        case "ACCEPTED": "person.crop.circle.badge.checkmark"
        case "SCHEDULED": "calendar"
        case "ON_THE_WAY": "car.fill"
        case "ARRIVED": "mappin.and.ellipse"
        case "COMPLETED": "checkmark.circle.fill"
        default: "circle"
        }
    }
}

/// Messages about one job, between the tenant (or staff) and the provider.
struct ChatView: View {
    @Environment(AppModel.self) private var model
    let workOrderId: String
    let title: String

    @State private var messages: [JobMessage] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if messages.isEmpty {
                            Text("No messages yet.").foregroundStyle(.secondary).padding(.top, 40)
                        }
                        ForEach(messages) { message in
                            Bubble(message: message, mine: message.sender == model.profile.subject).id(message.id)
                        }
                    }
                    .padding()
                }
                .onChange(of: messages.last?.id) { _, last in
                    if let last { withAnimation { scroller.scrollTo(last, anchor: .bottom) } }
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal) }
            HStack(alignment: .bottom) {
                TextField("Message", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.roundedBorder)
                Button {
                    Task { await send() }
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }
                .disabled(sending || draft.trimmed.isEmpty)
                .accessibilityLabel("Send")
            }
            .padding()
            .background(.bar)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            while !Task.isCancelled {
                if let latest = try? await model.service.messages(workOrderId) { messages = latest }
                try? await Task.sleep(for: .seconds(8))
            }
        }
    }

    private func send() async {
        sending = true
        defer { sending = false }
        do {
            messages.append(try await model.service.send(workOrderId, message: draft.trimmed))
            draft = ""
            error = nil
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

private struct Bubble: View {
    let message: JobMessage
    let mine: Bool

    var body: some View {
        HStack {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
                if !mine {
                    Text(message.role == "VENDOR" ? "Provider" : message.role == "STAFF" ? "Property manager" : "Tenant")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Text(message.body)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(mine ? Theme.accent : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                    .foregroundStyle(mine ? .white : .primary)
                Text(Format.dateTime(message.createdAt)).font(.caption2).foregroundStyle(.secondary)
            }
            if !mine { Spacer(minLength: 40) }
        }
    }
}
