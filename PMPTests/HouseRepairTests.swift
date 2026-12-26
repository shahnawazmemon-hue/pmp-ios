import Foundation
import Testing
@testable import PMP

/// A homeowner's repairs: choosing a pro nearby.
struct HouseRepairTests {

    @Test func aProShowsDistanceRatingAndCredentials() throws {
        let json = """
            {"providerId":"p1","businessName":"Quick Plumbing","trades":["PLUMBING"],"distanceKm":3.24,"rating":4.8,
             "ratingCount":12,"licensed":true,"insured":false,"vendorId":null}
            """
        let pro = try JSONDecoder().decode(HousePro.self, from: Data(json.utf8))
        #expect(pro.vendorId == nil)
        #expect(ProsSection.facts(pro) == "3.2 km · ★ 4.8 (12) · Licensed")
    }

    @Test func aHomeownersOpenRepairAsksThemToChooseAPro() throws {
        let json = """
            {"id":"r1","propertyId":"h1","category":"PLUMBING","urgency":"ROUTINE","title":"Leaking tap","status":"OPEN",
             "reportedBy":"me","escalated":false,"approval":"APPROVED","createdAt":"2026-12-25T16:00:00Z",
             "dispatchDueAt":"2026-12-26T16:00:00Z"}
            """
        let request = try JSONDecoder().decode(ServiceRequest.self, from: Data(json.utf8))
        #expect(RequestsView.progress(request, house: true).hasSuffix("Choose a pro to send it to."))
        #expect(RequestsView.progress(request).contains("A vendor will be sent"))
    }

    @Test func someoneTheyKnowIsCalledAndTheirPapersAreNotOnFile() throws {
        let json = """
            [{"id":"v1","name":"Uncle Joe","trades":["PLUMBING"],"phone":"+1 (217) 555-0100","userSubject":null,
              "licenseExpiresOn":null,"insuranceExpiresOn":null,"rating":null,"ratingCount":0,"active":true},
             {"id":"v2","name":"Fast Plumbing","trades":["PLUMBING"],"userSubject":"u2","licenseExpiresOn":"2026-01-01",
              "insuranceExpiresOn":"2099-01-01","rating":4.5,"ratingCount":2,"active":true}]
            """
        let mine = try JSONDecoder().decode([MyPro].self, from: Data(json.utf8))
        #expect(ProsSection.facts(mine[0], today: "2026-12-25") == "Licence and insurance not on file · +1 (217) 555-0100")
        #expect(ProsSection.call("+1 (217) 555-0100")?.absoluteString == "tel:+12175550100")
        #expect(mine[1].expired(on: "2026-12-25"))
        #expect(!mine[0].expired(on: "2026-12-25"))

        let market = [HousePro(providerId: "p1", businessName: "Fast Plumbing", trades: [], distanceKm: 1, ratingCount: 0, licensed: true, insured: true, vendorId: "v2"),
                      HousePro(providerId: "p2", businessName: "Other", trades: [], distanceKm: 2, ratingCount: 0, licensed: true, insured: true)]
        #expect(ProsSection.others(market, than: mine).map(\.providerId) == ["p2"])
    }

    @Test func aJobCanBeTakenBackUntilTheWorkStarts() {
        func order(_ status: String) -> WorkOrder {
            WorkOrder(id: status, requestId: "r1", vendorId: "v1", status: status, offeredAt: "2026-12-25T16:00:00Z")
        }
        #expect(TakeBackSection.offers([order("DECLINED"), order("ACCEPTED")]))
        #expect(!TakeBackSection.offers([order("IN_PROGRESS")]))
        #expect(!TakeBackSection.offers([order("DECLINED")]))
    }

    @Test func homeSaysWhatWaits() {
        #expect(HomeownerSection.waiting([HomeItem(kind: "REPAIR", title: "Tap"), HomeItem(kind: "BILL", title: "Fast"), HomeItem(kind: "BILL", title: "Slow")])
            == "1 repair to choose a pro for, under Repairs. 2 repair bills to pay on the web.")
    }

    @Test func aCitysBillIsReadInParts() throws {
        let json = """
            {"payee":"City of Springfield","category":"UTILITIES","total":{"amount":214.35,"currency":"USD"},"notes":[],
             "parts":[{"category":"ELECTRICITY","amount":112.40,"usage":812,"usageUnit":"kWh"},{"category":"SEWER_TRASH","amount":55.50}]}
            """
        let draft = try JSONDecoder().decode(HouseBillDraft.self, from: Data(json.utf8))
        #expect(draft.parts?.count == 2)
        #expect(BillPart.total(draft.parts ?? []) == Decimal(string: "167.90"))
        #expect(HouseCost.label("UTILITIES") == "Several utilities on one bill")
        #expect(!HouseCost.partCategories.contains { $0.value == "UTILITIES" || $0.value == "MORTGAGE" })
    }
}
