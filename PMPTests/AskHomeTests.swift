import Foundation
import Testing
@testable import PMP

/// Questions about the home go to the assistant with the conversation so far; the signed lease is the
/// manager's copy, never one the tenant uploaded.
@MainActor
@Suite(.serialized)
struct AskHomeTests {

    private func service() -> PMPService {
        let api = APIClient(baseURL: URL(string: "https://api.test")!, urlSession: StubProtocol.session(),
                            token: { "t0k" }, unauthorized: {})
        api.orgId = "org-1"
        return PMPService(api: api)
    }

    @Test func aQuestionCarriesTheLastTurns() async throws {
        StubProtocol.requests = []
        StubProtocol.handler = { _ in
            (200, Data(#"{"answer":"Yes, one cat.","quotes":["Tenant may keep one cat."],"fromLease":true,"leaseAttached":true,"suggest":"NONE","model":"qwen"}"#.utf8))
        }
        let history = (1...8).map { (fromTenant: $0 % 2 == 1, text: "turn \($0)") }
        let answer = try await service().askAboutHome(leaseId: "l1", question: "Can I have a cat?", history: history)
        #expect(answer.quotes == ["Tenant may keep one cat."])
        #expect(answer.fromLease)

        let request = try #require(StubProtocol.requests.first)
        #expect(request.url?.path == "/v1/assistant/ask-lease")
        let body = try #require(request.httpBodyStream.map(Self.read) ?? request.httpBody)
        let sent = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(sent["question"] as? String == "Can I have a cat?")
        let turns = try #require(sent["history"] as? [[String: Any]])
        #expect(turns.count == 6)
        #expect(turns.first?["text"] as? String == "turn 3")
    }

    @Test func theSignedLeaseIsTheManagersNewestCopy() async throws {
        StubProtocol.handler = { _ in
            (200, Data(#"""
            [{"id":"d1","ownerType":"LEASE","ownerId":"l1","kind":"LEASE_AGREEMENT","fileName":"v1.pdf","contentType":"application/pdf","sizeBytes":1,"status":"AVAILABLE","createdAt":"2027-01-01T10:00:00Z","uploadedBy":"manager"},
             {"id":"d2","ownerType":"LEASE","ownerId":"l1","kind":"LEASE_AGREEMENT","fileName":"v2.pdf","contentType":"application/pdf","sizeBytes":1,"status":"AVAILABLE","createdAt":"2027-01-02T10:00:00Z","uploadedBy":"manager"},
             {"id":"d3","ownerType":"LEASE","ownerId":"l1","kind":"LEASE_AGREEMENT","fileName":"mine.pdf","contentType":"application/pdf","sizeBytes":1,"status":"AVAILABLE","createdAt":"2027-01-03T10:00:00Z","uploadedBy":"tenant-1"}]
            """#.utf8))
        }
        let doc = try await service().signedLease(leaseId: "l1", parties: ["tenant-1"])
        #expect(doc?.id == "d2")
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
