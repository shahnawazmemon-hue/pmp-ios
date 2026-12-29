import Foundation
import Testing
@testable import PMP

/// A property owner's statements and payments.
struct OwnerAccountTests {

    @Test func aStatementAddsUp() throws {
        let json = """
            {"runId":"r1","owner":"ann","from":"2026-11-01","through":"2026-11-30","amount":1728.00,"properties":[
              {"propertyId":"p1","address":"12 Elm St, Springfield","keptBefore":180.00,"collected":4000.00,"collectedEarlier":-900.00,
               "repairs":500.00,"repairsEarlier":0.00,"feePercent":8,"fee":248.00,"adjustments":-120.00,"keptAfter":180.00,"toOwners":2232.00,
               "unassigned":null,"billsWaiting":null,"shares":[{"owner":"ann","percent":60.00,"amount":1339.20}],
               "notes":[{"note":"Insurance","amount":-120.00}]}]}
            """
        let statement = try JSONDecoder().decode(OwnerStatement.self, from: Data(json.utf8))
        let property = try #require(statement.properties.first)
        #expect(property.lines.reduce(0) { $0 + $1.amount } == property.toOwners)
        #expect(property.lines.map(\.note) == ["Rent and other money collected", "Kept from before", "Changes to earlier days", "Repairs paid",
                                               "Management fee", "Insurance", "Kept back for repairs"])
    }

    @Test func aPaymentSaysHowItCame() throws {
        let json = """
            {"balance":0,"paying":900.00,"payoutAccount":true,"statements":[],"payments":[
              {"id":"a","owner":"ann","amount":1500,"status":"PAID","method":"CHECK","reference":"1042","paidOn":"2026-12-05","createdAt":"2026-12-05T10:00:00Z"},
              {"id":"b","owner":"ann","amount":900,"status":"PAYING","method":"PAYOUT","reference":null,"paidOn":null,"createdAt":"2026-12-06T10:00:00Z"}]}
            """
        let account = try JSONDecoder().decode(OwnerAccount.self, from: Data(json.utf8))
        let check = OwnerAccountView.how(account.payments[0])
        #expect(check.hasPrefix("Check 1042") && check.contains("2026"))
        #expect(OwnerAccountView.how(account.payments[1]) == "To your bank account")
        #expect(account.paying == 900)
    }
}
