import SwiftUI

/// Questions about your home, answered from your lease and the house rules by the assistant. It quotes the lease, says when
/// the lease does not say, and points you to your manager or a repair request instead of guessing.
struct AskHomeView: View {
    @Environment(AppModel.self) private var model
    let lease: Lease
    /// Opens a new repair request (the tenant describes something broken).
    var reportRepair: (() -> Void)?

    struct Entry: Identifiable, Hashable {
        let id = UUID()
        let fromTenant: Bool
        let text: String
        var answer: HomeAnswer?
    }

    @State private var entries: [Entry] = []
    @State private var question = ""
    @State private var asking = false
    @State private var error: String?
    @State private var signedURL: URL?
    @State private var sentRepair: String?
    @State private var handedOff = false
    @State private var working = false
    @FocusState private var focused: Bool

    private let examples = ["Can I have a pet?", "When is rent due?", "How much notice do I give to move out?",
                            "Which utilities do I pay?"]

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                List {
                    Section {
                        Text("Ask about your lease and your home. Answers come from your lease; check with your manager for anything important.")
                            .font(.footnote).foregroundStyle(.secondary)
                        if let signedURL {
                            Link(destination: signedURL) { Label("Open your signed lease", systemImage: "doc.text") }
                        }
                    }
                    if entries.isEmpty {
                        Section("Try") {
                            ForEach(examples, id: \.self) { example in
                                Button(example) { Task { await ask(example) } }
                            }
                        }
                    }
                    ForEach(entries) { entry in
                        bubble(entry).id(entry.id).listRowSeparator(.hidden)
                    }
                    if asking {
                        HStack { ProgressView(); Text("Looking in your lease…").foregroundStyle(.secondary) }
                            .listRowSeparator(.hidden)
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
                .listStyle(.plain)
                .onChange(of: entries.count) { _, _ in
                    if let last = entries.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            HStack(alignment: .bottom) {
                TextField("Ask a question", text: $question, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .submitLabel(.send)
                    .onSubmit { Task { await ask(question) } }
                Button {
                    Task { await ask(question) }
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }
                .disabled(asking || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Ask")
            }
            .padding()
            .background(.bar)
        }
        .navigationTitle("Ask about your home")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadSignedLease() }
    }

    @ViewBuilder
    private func bubble(_ entry: Entry) -> some View {
        if entry.fromTenant {
            HStack {
                Spacer(minLength: 40)
                Text(entry.text).padding(10).background(Color.accentColor.opacity(0.15), in: .rect(cornerRadius: 14))
            }
        } else if let answer = entry.answer {
            VStack(alignment: .leading, spacing: 6) {
                Text(answer.answer)
                ForEach(answer.quotes, id: \.self) { quote in
                    Text("“\(quote)”").font(.footnote).italic().foregroundStyle(.secondary)
                        .padding(.leading, 8)
                        .overlay(alignment: .leading) { Rectangle().fill(.secondary.opacity(0.4)).frame(width: 2) }
                }
                if !answer.fromLease {
                    Text(answer.leaseAttached ? "Not from your lease's own words: check with your manager."
                         : "Your signed lease isn't in the app yet, so this is from your lease's terms only.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if answer.suggest == "REPORT_REPAIR", let draft = answer.repair {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Report this repair?").font(.footnote.bold())
                        Text(draft.title).font(.footnote)
                        if let d = draft.description { Text(d).font(.caption).foregroundStyle(.secondary) }
                        if sentRepair != nil {
                            Label("Sent. Follow it in Repairs.", systemImage: "checkmark.circle").font(.caption)
                        } else {
                            Button("Send repair request", systemImage: "paperplane") { Task { await send(draft) } }
                                .buttonStyle(.borderedProminent).font(.footnote).disabled(working)
                        }
                    }
                } else if answer.suggest == "REPORT_REPAIR" {
                    if let reportRepair {
                        Button("Report a repair", systemImage: "wrench.and.screwdriver", action: reportRepair)
                            .buttonStyle(.bordered).font(.footnote)
                    } else {
                        Label("Report it as a repair, with a photo, so it gets fixed.", systemImage: "wrench.and.screwdriver")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else if answer.suggest == "ASK_MANAGER" {
                    if handedOff {
                        Label("Sent to your manager. They'll reply in your inbox.", systemImage: "checkmark.circle").font(.caption)
                    } else {
                        Button("Ask my manager", systemImage: "person.crop.circle.badge.questionmark") { Task { await handOff() } }
                            .buttonStyle(.bordered).font(.footnote).disabled(working)
                    }
                }
            }
            .padding(10)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 14))
            .padding(.trailing, 40)
        }
    }

    private func ask(_ text: String) async {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !asking else { return }
        let history = entries.map { (fromTenant: $0.fromTenant, text: $0.answer?.answer ?? $0.text) }
        entries.append(Entry(fromTenant: true, text: q))
        question = ""
        asking = true
        error = nil
        defer { asking = false }
        do {
            let answer = try await model.service.askAboutHome(leaseId: lease.id, question: q, history: history)
            entries.append(Entry(fromTenant: false, text: answer.answer, answer: answer))
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func send(_ draft: HomeAnswer.RepairDraft) async {
        working = true
        defer { working = false }
        do {
            let created = try await model.service.report(lease: lease, kind: ProblemKind(rawValue: draft.trade) ?? .GENERAL,
                                                         urgency: Urgency(rawValue: draft.urgency) ?? .ROUTINE,
                                                         title: draft.title, description: draft.description ?? "")
            sentRepair = created.id
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func handOff() async {
        guard let last = entries.last(where: \.fromTenant) else { return }
        working = true
        defer { working = false }
        do {
            _ = try await model.service.handOff(leaseId: lease.id, question: last.text,
                                                history: entries.map { (fromTenant: $0.fromTenant, text: $0.answer?.answer ?? $0.text) })
            handedOff = true
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func loadSignedLease() async {
        let parties = Set(lease.parties.map(\.subject))
        guard let doc = try? await model.service.signedLease(leaseId: lease.id, parties: parties),
              let link = try? await model.service.downloadLink(doc.id) else { return }
        signedURL = link.url
    }
}
