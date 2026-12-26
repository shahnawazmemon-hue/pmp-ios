import Foundation
import Testing
@testable import PMP

struct RepairAnalysisTests {

    @Test func anAnalysisReadsInPlainWords() throws {
        let json = """
            {"requestId":"r1","workOrderId":"w1","propertyId":"p1","title":"Leak","trade":"PLUMBING","headline":"QUESTION",
             "summary":"The trap was replaced.","advice":null,"ask":"What took longer?",
             "price":{"verdict":"ABOVE_QUOTE","note":"Above the quote.","billed":420.00,"currency":"USD","estimateLow":null,"estimateHigh":null},
             "photos":{"verdict":"LOOKS_DONE","findings":["New trap"],"before":1,"after":2},"history":{"count":3,"spent":900.00},
             "hoursToFix":30,"model":"m","analysedAt":"2026-12-26T02:00:00Z"}
            """
        let a = try JSONDecoder().decode(RepairAnalysis.self, from: Data(json.utf8))
        #expect(a.headlineText == "Worth a question")
        #expect(a.priceText.hasSuffix("· Above the quote"))
        #expect(a.photosText == "They show it fixed")
        #expect(a.historyText.hasPrefix("3 plumbing repairs here in two years"))
    }

    @Test func oneWithoutPhotosOrABillStillReads() throws {
        let json = """
            {"requestId":"r1","title":"Leak","trade":"PLUMBING","headline":"NOT_SHOWN_YET",
             "price":{"verdict":"NO_INVOICE","note":"The vendor gave no invoice amount."},
             "photos":{"findings":[],"before":0,"after":0},"history":{"count":1,"spent":0},"analysedAt":"2026-12-26T02:00:00Z"}
            """
        let a = try JSONDecoder().decode(RepairAnalysis.self, from: Data(json.utf8))
        #expect(a.priceText == "No bill")
        #expect(a.photosText == "Not compared")
        #expect(a.historyText == "First plumbing repair here in two years")
    }
}
