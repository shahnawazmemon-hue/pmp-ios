import Foundation
import Testing
@testable import PMP

/// A vendor's invoice read by the assistant: attached to the job, checked, then read.
@MainActor
@Suite(.serialized)
struct InvoiceReadingTests {

    private func service() -> PMPService {
        let api = APIClient(baseURL: URL(string: "https://api.test")!, urlSession: StubProtocol.session(),
                            token: { "t0k" }, unauthorized: {})
        api.orgId = "org-1"
        return PMPService(api: api)
    }

    private let doc = #"{"id":"d1","ownerType":"WORK_ORDER","ownerId":"w1","kind":"INVOICE","fileName":"invoice.jpg","contentType":"image/jpeg","sizeBytes":3,"createdAt":"2026-12-17T10:00:00Z","status":"#

    @Test func anInvoiceIsAttachedCheckedAndRead() async throws {
        StubProtocol.requests = []
        StubProtocol.handler = { [doc] request in
            switch (request.httpMethod ?? "GET", request.url?.path ?? "") {
            case ("POST", "/v1/documents/uploads"):
                return (201, Data(#"{"documentId":"d1","uploadUrl":"https://store.test/put","headers":{},"expiresAt":"2026-12-17T11:00:00Z"}"#.utf8))
            case ("PUT", "/put"): return (200, Data())
            case ("POST", "/v1/documents/d1/complete"): return (200, Data((doc + #""PROCESSING"}"#).utf8))
            case ("GET", "/v1/documents"): return (200, Data(("[" + doc + #""AVAILABLE"}]"#).utf8))
            case ("POST", "/v1/assistant/read-invoice"):
                return (200, Data(#"""
                {"supplier":"Quick Plumbing","invoiceNumber":"INV-204","total":{"amount":310,"currency":"USD"},
                 "tax":{"amount":30,"currency":"USD"},"lines":[{"description":"Labour","amount":200},{"description":"Trap","amount":80}],
                 "notes":[],"model":"qwen"}
                """#.utf8))
            default: return (404, Data())
            }
        }
        let draft = try await service().readInvoice(Data([1, 2, 3]), contentType: "image/jpeg", name: "invoice.jpg",
                                                    workOrderId: "w1", wait: .milliseconds(1))
        #expect(draft.total == Money(amount: 310, currency: "USD"))
        #expect(draft.invoiceNumber == "INV-204")
        #expect(draft.lines.map(\.description) == ["Labour", "Trap"])

        let paths = StubProtocol.requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }
        #expect(paths.first == "POST /v1/documents/uploads")
        #expect(paths.contains("GET /v1/documents"))
        #expect(paths.last == "POST /v1/assistant/read-invoice")
        let upload = try #require(StubProtocol.requests.first)
        let body = try #require(upload.httpBodyStream.map(Self.read) ?? upload.httpBody)
        let sent = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        #expect(sent?["ownerType"] as? String == "WORK_ORDER")
        #expect(sent?["kind"] as? String == "INVOICE")
    }

    @Test func noAssistantMeansNoButton() async {
        StubProtocol.handler = { _ in (200, Data(#"{"enabled":false}"#.utf8)) }
        #expect(await service().assistantEnabled() == false)
        StubProtocol.handler = { _ in (500, Data()) }
        #expect(await service().assistantEnabled() == false)
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }
}
