import Foundation

/// A finished repair, looked at for its landlord: price, photos, and whether it keeps coming back. Advice only.
struct RepairAnalysis: Codable, Hashable, Identifiable {
    struct Price: Codable, Hashable {
        var verdict: String             // FAIR, HIGH, VERY_HIGH, UNUSUALLY_LOW, ABOVE_QUOTE, ABOVE_LIMIT, UNKNOWN, NO_INVOICE
        var note: String
        var billed: Decimal?
        var currency: String?
    }

    struct Photos: Codable, Hashable {
        var verdict: String?            // LOOKS_DONE, UNCLEAR, NOT_SHOWN, NO_PHOTOS; nil when not compared
        var findings: [String]
        var before: Int
        var after: Int
    }

    struct History: Codable, Hashable {
        var count: Int
        var spent: Decimal
    }

    var requestId: String
    var title: String
    var trade: String
    var headline: String                // FINE, NOT_SHOWN_YET, KEEPS_COMING_BACK, QUESTION
    var summary: String?
    var advice: String?
    var ask: String?
    var price: Price
    var photos: Photos
    var history: History
    var model: String?
    var analysedAt: String

    var id: String { requestId }

    var headlineText: String {
        switch headline {
        case "FINE": "Looks good"
        case "KEEPS_COMING_BACK": "Keeps coming back"
        case "QUESTION": "Worth a question"
        default: "No photo shows the result"
        }
    }

    var priceText: String {
        let words = switch price.verdict {
        case "FAIR": "Fair price"
        case "HIGH": "On the high side"
        case "VERY_HIGH": "Well above usual"
        case "UNUSUALLY_LOW": "Unusually low"
        case "ABOVE_QUOTE": "Above the quote"
        case "ABOVE_LIMIT": "Above the approved limit"
        case "NO_INVOICE": "No bill"
        default: "Nothing to compare with yet"
        }
        guard let billed = price.billed else { return words }
        return "\(Format.money(billed, currency: price.currency ?? "USD")) · \(words)"
    }

    var photosText: String {
        switch photos.verdict {
        case "LOOKS_DONE": "They show it fixed"
        case "UNCLEAR": "Not clear"
        case "NOT_SHOWN": "They don't show the fix"
        case "NO_PHOTOS": "None after the work"
        default: "Not compared"
        }
    }

    var historyText: String {
        let kind = Format.label(trade).lowercased()
        guard history.count > 1 else { return "First \(kind) repair here in two years" }
        return "\(history.count) \(kind) repairs here in two years, \(Format.money(history.spent, currency: price.currency ?? "USD")) in all"
    }
}

extension PMPService {
    /// Nil while there is none (the API answers 204), or when it isn't this person's to read (a tenant's own repair).
    func repairAnalysis(_ requestId: String) async throws -> RepairAnalysis? {
        do {
            return try await api.get("/v1/service-requests/\(requestId)/analysis") as RepairAnalysis
        } catch is DecodingError {
            return nil
        } catch let error as APIError where error.status == 403 || error.status == 404 {
            return nil
        }
    }

    /// The latest ones, of the properties this person owns or runs.
    func repairAnalyses(limit: Int = 5) async throws -> [RepairAnalysis] {
        try await api.get("/v1/repair-analyses", query: ["limit": String(limit)])
    }
}
