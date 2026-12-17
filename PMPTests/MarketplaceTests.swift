import Foundation
import Testing
@testable import PMP

/// Signing up as a marketplace provider.
@MainActor
struct MarketplaceTests {

    private func complete() -> ProviderForm {
        var form = ProviderForm()
        form.businessName = "  Northern Pipes "
        form.phone = "+1 907 555 0100"
        form.trades = ["PLUMBING", "HVAC"]
        form.baseLatitude = 61.2181
        form.baseLongitude = -149.9003
        form.licenseNumber = "AK-PL-1234"
        form.licenseExpiresOn = "2030-12-31"
        form.insuranceCarrier = "Acme Mutual"
        form.insurancePolicy = "GL-998877"
        form.insuranceExpiresOn = "2030-12-31"
        return form
    }

    @Test func aCompleteFormCanBeSentAndLeavesBlanksOut() throws {
        let form = complete()
        #expect(form.missing == nil)
        let json = try #require(String(data: try JSONEncoder().encode(form.body), encoding: .utf8))
        #expect(json.contains(#""businessName":"Northern Pipes""#))
        #expect(json.contains(#""trades":["HVAC","PLUMBING"]"#))
        #expect(!json.contains("contactName"))
        #expect(!json.contains("licenseRegion"))
    }

    @Test func theFormSaysWhatIsMissingFirst() {
        var form = complete()
        form.trades = []
        form.baseLatitude = nil
        #expect(form.missing == "at least one trade")
        form.trades = ["GENERAL"]
        #expect(form.missing == "where you work from")
    }

    @Test func anExpiryDayIsTheSameDayInThePickerAndInTheAPI() throws {
        let day = try #require(ProviderFormView.date("2030-12-31"))
        #expect(ProviderFormView.day(day) == "2030-12-31")
    }

    @Test func aProviderJobCarriesItsOrganization() throws {
        let json = #"""
        [{"orgId":"org-1","workOrder":{"id":"w1","requestId":"r1","vendorId":"v1","status":"OFFERED",
          "offeredAt":"2026-12-17T10:00:00Z","answerBy":"2026-12-17T10:05:00Z","autoOffered":true}}]
        """#
        let jobs = try JSONDecoder().decode([ProviderJob].self, from: Data(json.utf8))
        #expect(jobs.first?.orgId == "org-1")
        #expect(jobs.first?.id == "w1")
    }

    @Test func aPayoutShowsWhatReachesTheProviderAfterTheFee() throws {
        let json = #"""
        [{"orgId":"org-1","payout":{"id":"p1","amount":{"amount":200.0000,"currency":"USD"},"status":"PROCESSING",
          "createdAt":"2026-12-17T10:00:00Z","platformFee":{"amount":20.0000,"currency":"USD"}}}]
        """#
        let payouts = try JSONDecoder().decode([ProviderPayout].self, from: Data(json.utf8))
        #expect(payouts.first?.net == Money(amount: 180, currency: "USD"))
        #expect(payouts.first?.orgId == "org-1")
    }
}
