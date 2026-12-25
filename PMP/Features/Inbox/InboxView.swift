import SwiftUI

/// Everything the app told the person here, newest first: unread ones marked, tapping one opens what
/// it is about.
struct InboxView: View {
    @Environment(AppModel.self) private var model
    @State private var messages: Loadable<[InboxMessage]> = .loading

    var body: some View {
        NavigationStack {
            LoadableView(state: messages, retry: load) { list in
                if list.isEmpty {
                    ContentUnavailableView("Nothing yet", systemImage: "bell",
                                           description: Text("Messages about your lease, repairs and jobs show here."))
                } else {
                    List(list) { message in
                        Button { open(message) } label: { InboxRow(message: message) }
                            .buttonStyle(.plain)
                    }
                    .refreshable { await load() }
                }
            }
            .navigationTitle("Inbox")
            .toolbar {
                if model.unread > 0 {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Mark all read") {
                            Task {
                                await model.markRead()
                                await load()
                            }
                        }
                    }
                }
            }
        }
        .task(id: model.organization?.orgId) { await load() }
        // A push arrived while the app was open: show it here too
        .onChange(of: model.unread) { old, new in if new > old { Task { await load() } } }
    }

    private func load() async {
        do {
            messages = .loaded(try await model.service.inbox())
            model.refreshUnread()
        } catch {
            messages = .failed(AppModel.describe(error))
        }
    }

    private func open(_ message: InboxMessage) {
        Task {
            if message.isUnread {
                try? await model.service.markRead(message.id)
                model.refreshUnread()
            }
            model.open(link: message.link)     // also reads the rest of what was said about the same thing
            await load()
        }
    }
}

private struct InboxRow: View {
    let message: InboxMessage

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(message.isUnread ? Color.accentColor : .clear)
                .frame(width: 8, height: 8)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    if message.messageClass == "EMERGENCY" {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                    Text(message.title)
                        .font(.headline.weight(message.isUnread ? .semibold : .regular))
                    Spacer()
                    Text(Format.dateTime(message.sendAt)).font(.caption).foregroundStyle(.secondary)
                }
                if let body = message.body, !body.isEmpty {
                    Text(body).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                    TranslateButton(text: message.title + "\n" + body)
                }
            }
        }
        .contentShape(.rect)
        .padding(.vertical, 2)
    }
}
