import SwiftUI

/// Questions about a home, answered from its listing at any hour; what the listing doesn't say goes
/// to the landlord in a tour request. Hidden when the platform's assistant is off.
struct AskListing: View {
    @Environment(AppModel.self) private var model
    let unitId: String
    let askLandlord: () -> Void

    @State private var question = ""
    @State private var turns: [(fromVisitor: Bool, text: String)] = []
    @State private var busy = false
    @State private var pointToLandlord = false
    @State private var unavailable = false
    @State private var error: String?

    var body: some View {
        if unavailable {
            Button("Ask the landlord in a tour request", action: askLandlord).font(.subheadline)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(turns.enumerated()), id: \.offset) { _, turn in
                    Text(turn.fromVisitor ? "You: \(turn.text)" : turn.text)
                        .font(.subheadline)
                        .foregroundStyle(turn.fromVisitor ? .secondary : .primary)
                }
                if pointToLandlord {
                    Button("Ask the landlord in a tour request", action: askLandlord).font(.subheadline)
                }
                HStack {
                    TextField("Is parking included?", text: $question)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.send)
                        .onSubmit { Task { await ask() } }
                    Button(busy ? "…" : "Ask") { Task { await ask() } }
                        .disabled(busy || question.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
                Text("Answered automatically from the listing; the landlord has the final word.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func ask() async {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy else { return }
        busy = true
        defer { busy = false }
        let history = turns
        turns.append((true, q))
        question = ""
        do {
            let a = try await model.service.askListing(unitId, question: String(q.prefix(500)), history: history)
            turns.append((false, a.answer))
            pointToLandlord = a.askLandlord
            error = nil
        } catch let failure as APIError where failure.status == 501 {
            unavailable = true
        } catch let failure as APIError where failure.status == 429 {
            error = "Too many questions for now; try later or ask in a tour request."
        } catch {
            self.error = "Couldn't answer just now; ask in a tour request."
        }
    }
}
