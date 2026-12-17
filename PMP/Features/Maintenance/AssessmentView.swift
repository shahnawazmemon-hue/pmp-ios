import SwiftUI

/// What the assistant made of the photos: shown to the tenant on their request while they wait.
/// Safety warnings come first; the cost stays with the manager.
struct AssessmentSection: View {
    @Environment(AppModel.self) private var model
    let requestId: String
    /// Changes when photos were added, to ask again.
    var revision = 0

    @State private var assessment: Assessment?
    @State private var asking = false

    var body: some View {
        Group {
            switch assessment?.status {
            case "PENDING":
                Section("First look") {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Looking at your photos…").foregroundStyle(.secondary)
                    }
                }
            case "DONE":
                if let a = assessment { done(a) }
            case "FAILED":
                Section("First look") {
                    Text("The photos could not be read this time. Your manager has them.").foregroundStyle(.secondary)
                    Button(asking ? "Asking…" : "Try again") { Task { await ask() } }.disabled(asking)
                }
            default:
                EmptyView()   // OFF, or not asked: nothing to show
            }
        }
        .task(id: "\(requestId)-\(revision)") { await follow() }
    }

    @ViewBuilder
    private func done(_ a: Assessment) -> some View {
        if !a.safety.isEmpty {
            Section {
                ForEach(a.safety, id: \.self) { line in
                    Label(line, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            } header: {
                Text("Stay safe")
            } footer: {
                Text("If anyone is in danger, call 911.")
            }
        }
        Section {
            if let summary = a.summary { Text(summary) }
            if let advice = a.tenantAdvice {
                Label {
                    Text(advice)
                } icon: {
                    Image(systemName: "lightbulb").foregroundStyle(.tint)
                }
                .font(.subheadline)
            }
            HStack(spacing: 8) {
                if let trade = a.trade { Text(Format.label(trade)).font(.caption.weight(.semibold)) }
                if let urgency = a.urgency { StatusBadge(status: urgency) }
            }
        } header: {
            Text("First look")
        } footer: {
            Text("From photos, by an assistant. Your manager decides who comes and when.")
        }
    }

    /// Loads it, and while it is pending looks again every few seconds (up to two minutes).
    private func follow() async {
        for _ in 0..<40 {
            // try? flattens the optional: nil when there is none yet, or when it could not be loaded
            guard let latest = try? await model.service.assessment(ofRequest: requestId) else { return }
            assessment = latest
            guard latest.status == "PENDING" else { return }
            try? await Task.sleep(for: .seconds(3))
            if Task.isCancelled { return }
        }
    }

    private func ask() async {
        asking = true
        defer { asking = false }
        if let started = try? await model.service.assessWhenReady(requestId) {
            assessment = started
            await follow()
        }
    }
}
