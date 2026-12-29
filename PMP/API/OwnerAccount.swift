import Foundation

/// A property owner's account with their manager: what they are owed, their statements and payments. US dollars.
struct OwnerAccount: Codable, Hashable {
    struct Statement: Codable, Hashable, Identifiable {
        var runId: String
        var from: String
        var through: String
        var amount: Decimal
        var id: String { runId }
    }

    struct Payment: Codable, Hashable, Identifiable {
        var id: String
        var amount: Decimal
        /// PAYING, PAID or CANCELLED
        var status: String
        /// PAYOUT, CHECK, BANK_TRANSFER, CASH or OTHER
        var method: String
        var reference: String?
        var paidOn: String?
        var createdAt: String
    }

    /// Owed on approved statements and not paid yet; what is on its way is already off it.
    var balance: Decimal
    var paying: Decimal
    var payoutAccount: Bool
    var statements: [Statement]
    var payments: [Payment]
}

/// One approved statement: whole amounts for each property, and this owner's share of what went to the owners.
struct OwnerStatement: Codable, Hashable {
    struct Share: Codable, Hashable { var percent: Decimal; var amount: Decimal }
    struct Note: Codable, Hashable { var note: String; var amount: Decimal }

    struct Property: Codable, Hashable, Identifiable {
        var propertyId: String
        var address: String
        var keptBefore: Decimal
        var collected: Decimal
        var collectedEarlier: Decimal
        var repairs: Decimal
        var repairsEarlier: Decimal
        var fee: Decimal
        var keptAfter: Decimal
        var toOwners: Decimal
        var shares: [Share]
        var notes: [Note]
        var id: String { propertyId }

        /// What came in and went out, in order; it adds up to `toOwners`. Lines at zero are left out, except the rent.
        var lines: [Note] {
            let all = [Note(note: "Kept from before", amount: keptBefore), Note(note: "Changes to earlier days", amount: collectedEarlier),
                       Note(note: "Repairs paid", amount: -repairs), Note(note: "Changes to earlier repairs", amount: -repairsEarlier),
                       Note(note: "Management fee", amount: -fee)] + notes
                + [Note(note: keptAfter < 0 ? "Still to recover from later rent" : "Kept back for repairs", amount: -keptAfter)]
            return [Note(note: "Rent and other money collected", amount: collected)] + all.filter { $0.amount != 0 }
        }
    }

    var runId: String
    var from: String
    var through: String
    var amount: Decimal
    var properties: [Property]
}

extension PMPService {
    func ownerAccount() async throws -> OwnerAccount { try await api.get("/v1/me/owner-account") }

    func ownerStatement(_ runId: String) async throws -> OwnerStatement {
        try await api.get("/v1/reports/owner-payout-statement?runId=\(runId)")
    }
}
