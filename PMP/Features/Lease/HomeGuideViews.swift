import SwiftUI

/// A link to the home's guide, once the manager has published one.
struct HomeGuideLink: View {
    @Environment(AppModel.self) private var model
    let leaseId: String
    @State private var guide: HomeGuide?

    var body: some View {
        Group {
            if let guide {
                NavigationLink {
                    HomeGuideView(guide: guide)
                } label: {
                    Label("Your home's guide", systemImage: "book")
                }
            }
        }
        .task { guide = try? await model.service.homeGuide(leaseId: leaseId) }
    }
}

struct HomeGuideView: View {
    let guide: HomeGuide

    var body: some View {
        List(guide.sections, id: \.self) { section in
            Section(section.heading) { Text(section.text).textSelection(.enabled) }
        }
        .navigationTitle("Your home's guide")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// "Why is my bill higher?": the latest month against the one before, in the tenant's own language.
struct ExplainBillView: View {
    @Environment(AppModel.self) private var model
    let leaseId: String

    @State private var question = ""
    @State private var explanation: BillExplanation?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                TextField("Why is my bill higher this month?", text: $question, axis: .vertical).lineLimit(1...4)
                Button(busy ? "Looking…" : "Explain my bill") { Task { await ask() } }.disabled(busy)
            }
            if let e = explanation {
                Section { Text(e.answer) }
                Section("The bills") {
                    LabeledContent(e.month, value: Format.money(e.total, currency: e.currency))
                    if let before = e.previousMonth, let total = e.previousTotal {
                        LabeledContent(before, value: Format.money(total, currency: e.currency))
                    }
                    LabeledContent("Still owed", value: Format.money(e.stillOwed, currency: e.currency))
                }
                if e.model != nil {
                    Section("How it adds up") {
                        ForEach(e.reasons, id: \.self) { Text($0).font(.subheadline) }
                    }
                }
                if e.askManager {
                    Section { Text("The charges don't answer that fully. Ask your property manager.").font(.footnote) }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Your bill explained")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func ask() async {
        busy = true
        defer { busy = false }
        do {
            explanation = try await model.service.explainBill(leaseId: leaseId,
                                                               question: question.trimmingCharacters(in: .whitespacesAndNewlines))
            error = nil
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}
