import Foundation
import Testing
@testable import PMP

/// A house's costs by month, its trends and ways to save.
struct HouseTrendsTests {

    /// 24 months to December 2026.
    private func months(_ of: (Int) -> [String: Decimal]) -> [HouseInsights.Month] {
        (0..<24).map { i in
            HouseInsights.Month(month: String(format: "%d-%02d", 2025 + i / 12, i % 12 + 1), byCategory: of(23 - i))
        }
    }

    @Test func utilitiesAreSetAgainstLastYear() {
        let all = months { back in ["ELECTRICITY": back < 12 ? 120 : 100, "WATER": 50, "MORTGAGE": 1850] }
        #expect(HouseChart.views(all).map(\.value) == ["UTILITIES", "EVERYTHING", "ELECTRICITY", "WATER", "MORTGAGE"])
        let chart = HouseChart(all, view: "UTILITIES")
        #expect(chart.series == [HouseChart.before, HouseChart.now])
        #expect(chart.months.first == "2026-01" && chart.months.last == "2026-12")
        let said = chart.said("2026-12", currency: "USD")
        #expect(said.contains("170") && said.contains("150") && said.contains("a year earlier"))
    }

    @Test func everythingIsInGroups() {
        let chart = HouseChart(months { back in back == 0 ? ["WATER": 40, "UTILITIES": 10, "REPAIR": 300] : ["WATER": 40] }, view: "EVERYTHING")
        #expect(chart.series == ["Utilities", "Repairs and improvements"])
        #expect(chart.bars.filter { $0.month == "2026-12" }.map(\.amount) == [50, 300])
        #expect(chart.said("2026-12", currency: "USD").contains("350"))
    }

    @Test func oneMonthIsNotAChart() {
        #expect(HouseChart.views(months { $0 == 0 ? ["WATER": 40] : [:] }).isEmpty)
        let noLastYear = HouseChart(months { $0 < 3 ? ["WATER": 40] : [:] }, view: "WATER")
        #expect(noLastYear.series == [HouseChart.now] && noLastYear.bars.count == 3)
    }

    @Test func savingsShowOnlyWhenTheBillsSupportThem() throws {
        let json = """
            {"currency":"USD","months":[{"month":"2026-12","byCategory":{"WATER":90.0}}],
             "trends":[{"kind":"WATER","recent":65.00,"before":40.00,"percent":63,"against":"EARLIER","summary":"Water: more."}],
             "savings":{"low":376,"high":690,"needs":["Add your gas bills."],"ideas":[
              {"title":"A heat pump water heater","detail":"Yours is 14.","low":376,"high":630,"source":"ENERGY STAR","sourceUrl":"https://www.energystar.gov/x"},
              {"title":"Check for leaks","detail":"Watch the meter.","low":0,"high":60},
              {"title":"Your furnace is past its usual life","detail":"Have it serviced."}]}}
            """
        let insights = try JSONDecoder().decode(HouseInsights.self, from: Data(json.utf8))
        #expect(insights.months[0].byCategory["WATER"] == 90)
        let ideas = insights.savings.ideas
        let saves = try #require(ideas[0].saves("USD"))
        #expect(saves.contains("376") && saves.contains("630") && saves.hasSuffix("a year"))
        #expect(ideas[1].saves("USD")?.hasPrefix("Up to") == true)
        #expect(ideas[2].saves("USD") == nil)
    }
}
