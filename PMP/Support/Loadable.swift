import SwiftUI

/// What a screen shows while it loads data, when it failed, and when it has it.
enum Loadable<Value> {
    case loading
    case failed(String)
    case loaded(Value)

    var value: Value? {
        if case .loaded(let value) = self { return value }
        return nil
    }
}

struct LoadableView<Value, Content: View>: View {
    let state: Loadable<Value>
    let retry: () async -> Void
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        switch state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Could not load", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { Task { await retry() } }
            }
        case .loaded(let value):
            content(value)
        }
    }
}

/// Colored like the console's badges.
struct StatusBadge: View {
    let status: String

    var body: some View {
        Text(Format.label(status))
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }

    private var color: Color {
        switch status {
        case "ACTIVE", "PAID", "SETTLED", "COMPLETED": .green
        case "OPEN", "PARTIALLY_PAID", "PENDING", "OFFERED", "SUBMITTED": Theme.coral
        case "PROCESSING", "ASSIGNED", "ACCEPTED", "IN_PROGRESS", "REVIEWING", "APPROVED": Theme.accent
        case "FAILED", "RETURNED", "REJECTED", "DECLINED": .red
        default: .secondary
        }
    }
}
