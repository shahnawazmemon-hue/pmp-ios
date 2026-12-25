import SwiftUI

/// The tenant's notice to move out: the day, asked twice, since it can't be taken back in the app.
struct MoveOutNoticeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let lease: Lease
    let onGiven: (String) -> Void

    @State private var day: Date
    @State private var asking = false
    @State private var busy = false
    @State private var error: String?
    private let range: ClosedRange<Date>

    init(lease: Lease, onGiven: @escaping (String) -> Void) {
        self.lease = lease
        self.onGiven = onGiven
        range = Self.days(from: lease.startDate, to: lease.endDate)
        _day = State(initialValue: range.upperBound)
    }

    /// Today (or the lease's first day) to its last, as days in the phone's calendar.
    static func days(from start: String, to end: String, now: Date = .now) -> ClosedRange<Date> {
        let calendar = Calendar.current
        func local(_ iso: String) -> Date? {
            let p = iso.split(separator: "-").compactMap { Int($0) }
            return p.count == 3 ? calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) : nil
        }
        let first = max(calendar.startOfDay(for: now), local(start) ?? .distantPast)
        return first...max(first, local(end) ?? first)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Moving out on", selection: $day, in: range, displayedComponents: .date)
                } footer: {
                    Text("Check your lease for how much notice it asks for. Your manager is told, and the lease ends after that day.")
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle("Notice to move out")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "Sending…" : "Give notice") { asking = true }.disabled(busy)
                }
            }
            .confirmationDialog("Move out on \(Format.day(Format.today(day)))? You can't take this back in the app.",
                                isPresented: $asking, titleVisibility: .visible) {
                Button("Give notice", role: .destructive) { Task { await give() } }
            }
        }
    }

    private func give() async {
        busy = true
        defer { busy = false }
        do {
            let changed = try await model.service.giveNotice(leaseId: lease.id, moveOutDate: Format.today(day))
            onGiven(changed.moveOutDate ?? Format.today(day))
            dismiss()
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}
