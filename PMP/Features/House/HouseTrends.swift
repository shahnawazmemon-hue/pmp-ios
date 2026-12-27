import Charts
import SwiftUI

/// What the trends card can show, worked out from the months. The same rules as on the web.
struct HouseChart: Equatable {
    struct Bar: Identifiable, Equatable {
        let month: String
        let series: String
        let amount: Double
        var id: String { month + series }
    }

    static let utilities = "UTILITIES", everything = "EVERYTHING"
    static let now = "Last 12 months", before = "A year earlier"

    private static let utilityKinds = ["UTILITIES"] + HouseCost.partCategories.map(\.value)
    private static let groups: [(label: String, kinds: [String])] = [
        ("Utilities", utilityKinds), ("Mortgage, insurance, tax, HOA", ["MORTGAGE", "INSURANCE", "PROPERTY_TAX", "HOA"]),
        ("Repairs and improvements", ["REPAIR", "IMPROVEMENT"]), ("Other", ["OTHER"]),
    ]

    let months: [String]
    let bars: [Bar]
    /// In the order they are drawn, with one colour each.
    let series: [String]
    let stacked: Bool

    /// What there is enough of to chart: two months or more. Utilities first, as the mortgage dwarfs them in everything.
    static func views(_ months: [HouseInsights.Month]) -> [(value: String, label: String)] {
        func enough(_ kinds: [String]) -> Bool { months.count { total($0, kinds) > 0 } >= 2 }
        var out: [(value: String, label: String)] = []
        if enough(utilityKinds) { out.append((utilities, "All utilities")) }
        if enough(HouseCost.categories.map(\.value)) { out.append((everything, "Everything")) }
        return out + HouseCost.categories.filter { $0.value != utilities && enough([$0.value]) }
    }

    /// Everything in groups; one kind, or the utilities, against the same months a year before when there are any.
    init(_ all: [HouseInsights.Month], view: String) {
        let last = Array(all.suffix(12))
        months = last.map(\.month)
        stacked = view == Self.everything
        var bars: [Bar] = []
        var series: [String] = []
        if view == Self.everything {
            for group in Self.groups {
                let found = last.map { Bar(month: $0.month, series: group.label, amount: Self.total($0, group.kinds)) }.filter { $0.amount > 0 }
                if !found.isEmpty { series.append(group.label); bars += found }
            }
        } else {
            let kinds = view == Self.utilities ? Self.utilityKinds : [view]
            let earlier = Array(all.dropLast(12).suffix(12))
            if earlier.count == last.count {
                let found = zip(last, earlier).map { Bar(month: $0.month, series: Self.before, amount: Self.total($1, kinds)) }.filter { $0.amount > 0 }
                if !found.isEmpty { series.append(Self.before); bars += found }
            }
            series.append(Self.now)
            bars += last.map { Bar(month: $0.month, series: Self.now, amount: Self.total($0, kinds)) }.filter { $0.amount > 0 }
        }
        self.bars = bars
        self.series = series
    }

    /// "December 2026: $180 (a year earlier $150)", or each group and the total.
    func said(_ month: String, currency: String) -> String {
        func amount(_ v: Double) -> String { Format.whole(Decimal(v), currency: currency) }
        let here = bars.filter { $0.month == month }
        let name = Self.name(month)
        if stacked {
            guard !here.isEmpty else { return "\(name): no bills" }
            let parts = here.map { "\($0.series) \(amount($0.amount))" }.joined(separator: " · ")
            return "\(name): \(amount(here.reduce(0) { $0 + $1.amount })) in all\n\(parts)"
        }
        let current = here.first { $0.series == Self.now }.map { amount($0.amount) } ?? "no bills"
        guard let earlier = here.first(where: { $0.series == Self.before }) else { return "\(name): \(current)" }
        return "\(name): \(current) (a year earlier \(amount(earlier.amount)))"
    }

    static func name(_ month: String) -> String {
        guard let date = Format.calendarDate(month + "-01") else { return month }
        return date.formatted(Date.FormatStyle(timeZone: .gmt).month(.wide).year())
    }

    /// "J", "F", …: twelve fit under a chart on any iPhone.
    static func letter(_ month: String) -> String {
        guard let date = Format.calendarDate(month + "-01") else { return month }
        return date.formatted(Date.FormatStyle(timeZone: .gmt).month(.narrow))
    }

    private static func total(_ month: HouseInsights.Month, _ kinds: [String]) -> Double {
        NSDecimalNumber(decimal: kinds.reduce(Decimal(0)) { $0 + (month.byCategory[$1] ?? 0) }).doubleValue
    }

    /// Told apart with any colour vision, in light and dark. A colour belongs to its series, whatever else is shown.
    static func color(_ series: String) -> Color {
        switch series {
        case before: pair(0xB6BFCC, 0x56606F)
        case "Mortgage, insurance, tax, HOA": pair(0xF47230, 0xE76624)
        case "Repairs and improvements": pair(0x00B894, 0x00A888)
        case "Other": pair(0xF2A600, 0xD28E05)
        default: pair(0x257DE0, 0x338CED)
        }
    }

    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        func rgb(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        let day = rgb(light), night = rgb(dark)
        return Color(uiColor: UIColor { @Sendable traits in traits.userInterfaceStyle == .dark ? night : day })
    }
}

/// The house's costs month by month, against last year where there are bills, and how each utility is moving.
struct TrendsCard: View {
    let insights: HouseInsights
    @State private var chosen: String?
    @State private var touched: String?

    var body: some View {
        let views = HouseChart.views(insights.months)
        let any = insights.months.contains { !$0.byCategory.isEmpty }
        if let first = views.first {
            let view = views.contains { $0.value == chosen } ? (chosen ?? first.value) : first.value
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Trends", systemImage: "chart.bar").font(.headline)
                    Spacer()
                    Picker("Show", selection: Binding(get: { view }, set: { chosen = $0; touched = nil })) {
                        ForEach(views, id: \.value) { Text($0.label).tag($0.value) }
                    }
                    .labelsHidden()
                }
                MonthsChart(chart: HouseChart(insights.months, view: view), currency: insights.currency, touched: $touched)
                ForEach(insights.trends, id: \.kind) { Text($0.summary).font(.caption).foregroundStyle(.secondary) }
            }
            .card()
        } else if any {
            VStack(alignment: .leading, spacing: 6) {
                Label("Trends", systemImage: "chart.bar").font(.headline)
                Text("One month of bills so far. Charts start with the second, and your older bills count too: most utilities' websites keep the last year or two as PDFs.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .card()
        }
    }
}

private struct MonthsChart: View {
    let chart: HouseChart
    let currency: String
    @Binding var touched: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(chart.said(touched ?? chart.months.last ?? "", currency: currency)).font(.caption)
            Chart {
                ForEach(chart.bars) { bar in
                    if chart.stacked {
                        BarMark(x: .value("Month", bar.month), y: .value("Amount", bar.amount), width: .ratio(0.6))
                            .foregroundStyle(by: .value("Kind", bar.series))
                    } else {
                        BarMark(x: .value("Month", bar.month), y: .value("Amount", bar.amount))
                            .foregroundStyle(by: .value("Year", bar.series))
                            .position(by: .value("Year", bar.series))
                            .cornerRadius(3)
                    }
                }
            }
            .chartXScale(domain: chart.months)
            .chartForegroundStyleScale(domain: chart.series, range: chart.series.map(HouseChart.color))
            .chartLegend(chart.series.count > 1 ? .visible : .hidden)
            .chartXAxis {
                AxisMarks(values: chart.months) { value in
                    AxisValueLabel { if let month = value.as(String.self) { Text(HouseChart.letter(month)) } }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel { if let amount = value.as(Double.self) { Text(Format.whole(Decimal(amount), currency: currency)) } }
                }
            }
            .chartXSelection(value: $touched)
            .frame(height: 190)
        }
    }
}

/// Published rules of thumb on the house's own bills, with their source, and prices that crept up.
struct SavingsCard: View {
    let savings: HouseInsights.Savings
    let currency: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Ways to save", systemImage: "leaf").font(.headline)
            if savings.ideas.count(where: { $0.high != nil }) > 1, let all = SavingIdea.range(savings.low, savings.high, currency) {
                Text("\(all), if every idea with a figure fits your house. These are estimates.").font(.subheadline)
            }
            ForEach(savings.ideas, id: \.title) { idea in
                VStack(alignment: .leading, spacing: 3) {
                    Text(idea.title).font(.subheadline.bold())
                    if let saves = idea.saves(currency) { Text(saves).font(.subheadline).foregroundStyle(.green) }
                    Text(idea.detail).font(.caption).foregroundStyle(.secondary)
                    if let source = idea.source, let link = idea.sourceUrl.flatMap(URL.init(string:)), link.scheme == "https" {
                        Link(source, destination: link).font(.caption)
                    }
                }
            }
            ForEach(savings.needs, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
        }
        .card()
    }
}
