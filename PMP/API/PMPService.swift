import Foundation

/// The calls the app makes, typed. Each matches an API endpoint (see pmp-backend's README).
struct PMPService {
    let api: APIClient

    func organizations() async throws -> [Membership] {
        try await api.get("/v1/me/organizations", sendOrg: false)
    }

    // ---- leases ----

    func myLeases() async throws -> [Lease] { try await api.get("/v1/me/leases") }

    func lease(_ id: String) async throws -> Lease { try await api.get("/v1/leases/\(id)") }

    func balance(_ leaseId: String) async throws -> LeaseBalance { try await api.get("/v1/leases/\(leaseId)/balance") }

    func charges(_ leaseId: String) async throws -> [Charge] { try await api.get("/v1/leases/\(leaseId)/charges") }

    func payments(_ leaseId: String) async throws -> [Payment] { try await api.get("/v1/leases/\(leaseId)/payments") }

    // ---- paying ----

    func paymentMethods() async throws -> [PaymentMethod] { try await api.get("/v1/me/payment-methods") }

    /// Before the provider's sheet (or, with `receive`, its payout onboarding page).
    func setupPaymentMethod(type: String, receive: Bool) async throws -> MethodSetup {
        struct Body: Encodable { let type: String; let receive: Bool }
        return try await api.post("/v1/me/payment-methods/setup", body: Body(type: type, receive: receive))
    }

    /// Stripe: the SetupIntent's id, or the payout account once onboarded. The API's fake provider
    /// takes test tokens ("fake_tok_visa", "fake_tok_bank").
    func addPaymentMethod(type: String, providerToken: String) async throws -> PaymentMethod {
        struct Body: Encodable { let type: String; let providerToken: String }
        return try await api.post("/v1/me/payment-methods", body: Body(type: type, providerToken: providerToken))
    }

    /// One key per attempt the person makes: a retry after a lost answer is not a second payment.
    func pay(leaseId: String, methodId: String, amount: Decimal, currency: String, idempotencyKey: String) async throws -> Payment {
        struct Body: Encodable { let methodId: String; let amount: String; let currency: String }
        return try await api.post("/v1/leases/\(leaseId)/payments",
                                  body: Body(methodId: methodId, amount: Self.plain(amount), currency: currency),
                                  headers: ["Idempotency-Key": idempotencyKey])
    }

    // ---- maintenance ----

    func myRequests() async throws -> [ServiceRequest] { try await api.get("/v1/me/service-requests") }

    func report(lease: Lease, kind: ProblemKind, urgency: Urgency, title: String, description: String) async throws -> ServiceRequest {
        struct Body: Encodable {
            let propertyId: String; let leaseId: String; let category: String; let urgency: String
            let title: String; let description: String?
        }
        return try await api.post("/v1/service-requests", body: Body(
            propertyId: lease.propertyId, leaseId: lease.id, category: kind.rawValue, urgency: urgency.rawValue,
            title: title, description: description.isEmpty ? nil : description))
    }

    // ---- round 2 ----

    func home(_ leaseId: String) async throws -> Home { try await api.get("/v1/leases/\(leaseId)/home") }

    /// Nil when autopay is off (the API answers 404).
    func autopay(_ leaseId: String) async throws -> Autopay? {
        do {
            return try await api.get("/v1/leases/\(leaseId)/autopay") as Autopay
        } catch let error as APIError where error.status == 404 {
            return nil
        }
    }

    func setAutopay(_ leaseId: String, methodId: String, maxAmount: Decimal, currency: String) async throws -> Autopay {
        struct Body: Encodable { let methodId: String; let maxAmount: String; let currency: String }
        return try await api.put("/v1/leases/\(leaseId)/autopay",
                                 body: Body(methodId: methodId, maxAmount: Self.plain(maxAmount), currency: currency))
    }

    func stopAutopay(_ leaseId: String) async throws { try await api.delete("/v1/leases/\(leaseId)/autopay") }

    // ---- inbox ----

    func inbox(limit: Int = 100) async throws -> [InboxMessage] {
        try await api.get("/v1/me/notifications", query: ["limit": String(limit)])
    }

    func unreadCount() async throws -> Int {
        struct Unread: Decodable { let unread: Int }
        let answer: Unread = try await api.get("/v1/me/notifications/unread")
        return answer.unread
    }

    func markRead(_ messageId: String) async throws {
        let _: APIClient.Empty = try await api.post("/v1/me/notifications/\(messageId)/read", body: APIClient.Empty())
    }

    /// Everything read, or only what was said about one link. Returns what is still unread.
    func markAllRead(link: String? = nil) async throws -> Int {
        struct Body: Encodable { let link: String? }
        struct Unread: Decodable { let unread: Int }
        let answer: Unread = try await api.post("/v1/me/notifications/read", body: Body(link: link))
        return answer.unread
    }

    /// One repair, for opening it from a notification.
    func request(_ id: String) async throws -> ServiceRequest { try await api.get("/v1/service-requests/\(id)") }

    // ---- push ----

    /// This phone receives the person's push messages (Apple's device token, in hex).
    func registerDevice(token: String, environment: String, bundleId: String?) async throws {
        struct Body: Encodable { let token: String; let environment: String; let bundleId: String? }
        let _: APIClient.Empty = try await api.put("/v1/me/devices", body: Body(token: token, environment: environment, bundleId: bundleId))
    }

    func unregisterDevice(token: String) async throws { try await api.delete("/v1/me/devices/\(token)") }

    func myVendors() async throws -> [Vendor] { try await api.get("/v1/me/vendors") }

    func myWorkOrders() async throws -> [WorkOrder] { try await api.get("/v1/vendor/work-orders") }

    func job(_ workOrderId: String) async throws -> Job { try await api.get("/v1/work-orders/\(workOrderId)/job") }

    func accept(_ workOrderId: String) async throws -> WorkOrder {
        try await api.post("/v1/work-orders/\(workOrderId)/accept", body: APIClient.Empty())
    }

    func decline(_ workOrderId: String, reason: String) async throws -> WorkOrder {
        struct Body: Encodable { let reason: String }
        return try await api.post("/v1/work-orders/\(workOrderId)/decline", body: Body(reason: reason))
    }

    func checkIn(_ workOrderId: String, latitude: Double, longitude: Double) async throws -> WorkOrder {
        struct Body: Encodable { let latitude: Double; let longitude: Double }
        return try await api.post("/v1/work-orders/\(workOrderId)/check-in", body: Body(latitude: latitude, longitude: longitude))
    }

    func complete(_ workOrderId: String, notes: String, invoice: Decimal?, currency: String) async throws -> WorkOrder {
        struct Body: Encodable { let notes: String?; let invoiceAmount: String?; let currency: String? }
        return try await api.post("/v1/work-orders/\(workOrderId)/complete", body: Body(
            notes: notes.isEmpty ? nil : notes, invoiceAmount: invoice.map(Self.plain), currency: invoice == nil ? nil : currency))
    }

    func myBills() async throws -> [VendorBill] { try await api.get("/v1/vendor/bills") }

    func myPayouts() async throws -> [Payout] { try await api.get("/v1/me/payouts") }

    func collect(_ payoutId: String, methodId: String) async throws -> Payout {
        struct Body: Encodable { let methodId: String }
        return try await api.post("/v1/me/payouts/\(payoutId)/collect", body: Body(methodId: methodId))
    }

    /// Nil when none is set (the API answers 404).
    func payoutAccount() async throws -> PaymentMethod? {
        do {
            return try await api.get("/v1/me/payout-account") as PaymentMethod
        } catch let error as APIError where error.status == 404 {
            return nil
        }
    }

    func setPayoutAccount(_ methodId: String) async throws -> PaymentMethod {
        struct Body: Encodable { let methodId: String }
        return try await api.put("/v1/me/payout-account", body: Body(methodId: methodId))
    }

    /// "1850.5" -> "1850.50": the API takes amounts as plain decimal strings.
    // ---- photos and ratings ----

    func workOrders(forRequest requestId: String) async throws -> [WorkOrder] {
        try await api.get("/v1/service-requests/\(requestId)/work-orders")
    }

    func photos(ofRequest requestId: String) async throws -> [Document] {
        let all: [Document] = try await api.get("/v1/documents", query: ["ownerType": "SERVICE_REQUEST", "ownerId": requestId])
        // Being scanned (a few seconds after upload) or ready
        return all.filter { $0.kind == "PHOTO" && ($0.status == "AVAILABLE" || $0.status == "PROCESSING") }
    }

    func downloadLink(_ documentId: String, rendition: Rendition? = nil) async throws -> DownloadLink {
        try await api.get("/v1/documents/\(documentId)/download", query: ["rendition": rendition?.rawValue])
    }

    /// A JPEG onto a request: the API signs the upload for this exact size and type, the phone sends it
    /// straight to storage, then the API checks it arrived.
    func addPhoto(_ jpeg: Data, toRequest requestId: String, name: String) async throws -> Document {
        struct Body: Encodable {
            let ownerType = "SERVICE_REQUEST"
            let ownerId: String
            let kind = "PHOTO"
            let fileName: String
            let contentType = "image/jpeg"
            let sizeBytes: Int
        }
        let ticket: UploadTicket = try await api.post("/v1/documents/uploads",
                                                      body: Body(ownerId: requestId, fileName: name, sizeBytes: jpeg.count))
        try await api.upload(jpeg, to: ticket.uploadUrl, headers: ticket.headers)
        return try await api.post("/v1/documents/\(ticket.documentId)/complete", body: APIClient.Empty())
    }

    /// A file onto a request (a video, or a photo given as a file): signed upload, straight to storage, checked.
    func addFile(_ url: URL, toRequest requestId: String, kind: String, contentType: String, name: String) async throws -> Document {
        struct Body: Encodable {
            let ownerType = "SERVICE_REQUEST"
            let ownerId: String
            let kind: String
            let fileName: String
            let contentType: String
            let sizeBytes: Int
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let ticket: UploadTicket = try await api.post("/v1/documents/uploads", body: Body(
            ownerId: requestId, kind: kind, fileName: name, contentType: contentType, sizeBytes: data.count))
        try await api.upload(data, to: ticket.uploadUrl, headers: ticket.headers)
        return try await api.post("/v1/documents/\(ticket.documentId)/complete", body: APIClient.Empty())
    }

    /// Every photo and video on a request, whatever its state.
    func media(ofRequest requestId: String) async throws -> [Document] {
        let all: [Document] = try await api.get("/v1/documents", query: ["ownerType": "SERVICE_REQUEST", "ownerId": requestId])
        return all.filter { $0.kind == "PHOTO" || $0.kind == "VIDEO" }
    }

    /// Nil when nobody asked for one yet (the API answers 404).
    func assessment(ofRequest requestId: String) async throws -> Assessment? {
        do {
            return try await api.get("/v1/service-requests/\(requestId)/assessment") as Assessment
        } catch let error as APIError where error.status == 404 {
            return nil
        }
    }

    /// Has the assistant read the request once its pictures have passed the virus check (a few seconds
    /// after upload): waits up to a minute for them, then asks.
    func assessWhenReady(_ requestId: String) async throws -> Assessment? {
        for _ in 0..<30 {
            let media = try await media(ofRequest: requestId)
            if !media.isEmpty && !media.contains(where: { $0.status == "PROCESSING" || $0.status == "PENDING_UPLOAD" }) {
                guard media.contains(where: { $0.status == "AVAILABLE" }) else { return nil }
                return try await api.post("/v1/service-requests/\(requestId)/assessment", body: APIClient.Empty())
            }
            try await Task.sleep(for: .seconds(2))
        }
        return nil
    }

    /// Nil when the job has not been rated (the API answers 404).
    func rating(_ workOrderId: String) async throws -> Rating? {
        do {
            return try await api.get("/v1/work-orders/\(workOrderId)/rating") as Rating
        } catch let error as APIError where error.status == 404 {
            return nil
        }
    }

    func rate(_ workOrderId: String, stars: Int, comment: String) async throws -> Rating {
        struct Body: Encodable { let stars: Int; let comment: String? }
        let text = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await api.post("/v1/work-orders/\(workOrderId)/rating", body: Body(stars: stars, comment: text.isEmpty ? nil : text))
    }

    static func plain(_ amount: Decimal) -> String {
        var value = amount
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 2, .bankers)
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        formatter.usesGroupingSeparator = false
        return formatter.string(from: rounded as NSDecimalNumber) ?? "\(rounded)"
    }
}
