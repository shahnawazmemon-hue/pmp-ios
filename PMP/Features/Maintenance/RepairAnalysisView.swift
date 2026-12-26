import SwiftUI

/// On a finished repair, for the homeowner: what the assistant makes of it.
struct RepairAnalysisSection: View {
    let analysis: RepairAnalysis

    var body: some View {
        Section {
            LabeledContent("Repair analysis", value: analysis.headlineText)
            AnalysisLines(analysis: analysis)
        } footer: {
            Text("Written by an assistant to help you decide. It can be wrong; look at the photos yourself.")
        }
    }
}

struct AnalysisLines: View {
    let analysis: RepairAnalysis

    var body: some View {
        if let summary = analysis.summary { Text(summary).font(.subheadline) }
        if let advice = analysis.advice {
            Label(advice, systemImage: "lightbulb").font(.subheadline)
        }
        VStack(alignment: .leading, spacing: 2) {
            Text(analysis.priceText).font(.subheadline)
            Text(analysis.price.note).font(.caption).foregroundStyle(.secondary)
        }
        LabeledContent("Photos", value: analysis.photosText).font(.subheadline)
        Text(analysis.historyText).font(.caption).foregroundStyle(.secondary)
        if let ask = analysis.ask {
            Text("You could ask: \u{201C}\(ask)\u{201D}").font(.caption)
        }
    }
}

/// On an owner's Today page: the latest finished repairs, each opening to its analysis.
struct RecentAnalysesCard: View {
    @Environment(AppModel.self) private var model
    @State private var recent: [RepairAnalysis] = []

    var body: some View {
        Group {
            if recent.isEmpty {
                Color.clear.frame(height: 0)      // something to load from while there is nothing to show
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Finished repairs, analysed").font(.headline)
                    ForEach(recent) { analysis in
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 8) { AnalysisLines(analysis: analysis) }
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(analysis.title).font(.subheadline)
                                Text(analysis.headlineText).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Text("Written by an assistant to help you decide. It can be wrong.").font(.caption2).foregroundStyle(.secondary)
                }
                .card()
            }
        }
        .task { recent = (try? await model.service.repairAnalyses()) ?? [] }
    }
}
