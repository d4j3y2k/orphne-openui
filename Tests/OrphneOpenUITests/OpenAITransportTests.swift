import Foundation
import Testing
@testable import OrphneOpenUI

// The OpenAI Responses transport against recorded bytes. Nothing here reaches the network: requests are
// answered by a URLProtocol stub.

final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status: Int
        var body: Data
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var replies: [String: Reply] = [:]
    nonisolated(unsafe) private static var seen: [String: URLRequest] = [:]

    static func set(_ reply: Reply, for host: String) { lock.withLock { replies[host] = reply } }
    static func request(for host: String) -> URLRequest? { lock.withLock { seen[host] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host ?? ""
        let reply = Self.lock.withLock {
            Self.seen[host] = request
            return Self.replies[host]
        } ?? Reply(status: 500, body: Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": reply.status == 200 ? "text/event-stream" : "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite struct OpenAITransportTests {
    /// A stream as the API sends it: an `event:` line, a `data:` line, a blank line.
    static func sse(_ events: [(String, String)]) -> Data {
        Data(events.map { "event: \($0.0)\ndata: \($0.1)\n\n" }.joined().utf8)
    }

    static let patch = "r7 = Stutter([\"m7\"], \"roll\", hats, 7, 8, $roll)\nroot = Patch([], [], [], [r7], [])"

    static func delta(_ text: String) -> (String, String) {
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: [
            "type": "response.output_text.delta", "delta": text, "item_id": "msg_1", "output_index": 1, "content_index": 0, "sequence_number": 4,
        ]), as: UTF8.self)
        return ("response.output_text.delta", json)
    }

    static let created = ("response.created", #"{"type":"response.created","sequence_number":0,"response":{"id":"resp_1","status":"in_progress","model":"gpt-5.6-terra"}}"#)
    static let completed = ("response.completed", #"{"type":"response.completed","sequence_number":9,"response":{"id":"resp_1","status":"completed","model":"gpt-5.6-terra-2026-10-01","error":null,"incomplete_details":null}}"#)

    func transport(host: String, _ reply: StubProtocol.Reply, key: String? = "sk-test-not-a-key") -> OpenAIResponsesTransport {
        StubProtocol.set(reply, for: host)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return OpenAIResponsesTransport(endpoint: URL(string: "https://\(host)/v1/responses")!, session: URLSession(configuration: configuration)) { key }
    }

    func collect(_ transport: OpenAIResponsesTransport) async throws -> [String] {
        var out: [String] = []
        for try await piece in transport.stream(WriterRequest(system: "SYSTEM", turns: [WriterTurn(.user, "the mark")])) { out.append(piece) }
        return out
    }

    @Test func eventLinesAreRead() {
        #expect(ResponsesStreamEvent.parse(line: "data: " + Self.delta("r7 = ").1) == .text("r7 = "))
        #expect(ResponsesStreamEvent.parse(line: "event: response.output_text.delta") == nil)
        #expect(ResponsesStreamEvent.parse(line: "") == nil)
        #expect(ResponsesStreamEvent.parse(line: ": keep-alive") == nil)
        #expect(ResponsesStreamEvent.parse(line: "data: [DONE]") == .done)
        #expect(ResponsesStreamEvent.parse(line: "data: " + Self.created.1) == .other("response.created"))
        #expect(ResponsesStreamEvent.parse(line: "data: " + Self.completed.1) == .completed(model: "gpt-5.6-terra-2026-10-01"))
        #expect(ResponsesStreamEvent.parse(line: #"data: {"type":"response.incomplete","response":{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"}}}"#)
            == .incomplete(reason: "max_output_tokens"))
        #expect(ResponsesStreamEvent.parse(line: #"data: {"type":"response.failed","response":{"status":"failed","error":{"code":"server_error","message":"boom"}}}"#)
            == .failed(code: "server_error", message: "boom"))
        #expect(ResponsesStreamEvent.parse(line: #"data: {"type":"error","code":"rate_limit_exceeded","message":"slow down","param":null}"#)
            == .failed(code: "rate_limit_exceeded", message: "slow down"))
        #expect(ResponsesStreamEvent.parse(line: #"data: {"type":"response.refusal.delta","delta":"I can't"}"#) == .refusal("I can't"))
        #expect(ResponsesStreamEvent.parse(line: "data: not json") == nil)
    }

    @Test func theRequestIsShapedAsTheDocsSay() async throws {
        let transport = transport(host: "shape.test", .init(status: 200, body: Self.sse([Self.created, Self.delta("x = 1"), Self.completed])))
        let request = WriterRequest(system: "SYSTEM", turns: [WriterTurn(.user, "the mark"), WriterTurn(.assistant, "x = 1"), WriterTurn(.user, "repair")])
        let body = transport.body(for: request)
        #expect(body["model"] as? String == "gpt-5.6-terra")
        #expect(body["instructions"] as? String == "SYSTEM")
        #expect(body["stream"] as? Bool == true && body["store"] as? Bool == false)
        #expect((body["reasoning"] as? [String: String]) == ["effort": "low"])
        #expect(body["max_output_tokens"] as? Int == 8000)
        #expect((body["input"] as? [[String: String]]) == [
            ["role": "user", "content": "the mark"], ["role": "assistant", "content": "x = 1"], ["role": "user", "content": "repair"],
        ])
        #expect(Set(body.keys) == ["model", "instructions", "input", "reasoning", "max_output_tokens", "store", "stream"])

        let sent = try transport.urlRequest(for: request, key: "sk-test-not-a-key")
        #expect(sent.httpMethod == "POST" && sent.url?.path == "/v1/responses")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test-not-a-key")
        #expect(sent.value(forHTTPHeaderField: "Content-Type") == "application/json")
        // Switching model or effort is a change of one value.
        let other = WriterConfiguration(model: "gpt-6.1-terra", effort: "none").transport { "k" } as? OpenAIResponsesTransport
        #expect(other?.body(for: request)["model"] as? String == "gpt-6.1-terra")
        #expect(WriterConfiguration(provider: "someone-else").transport { "k" } == nil)
    }

    @Test func aStreamYieldsItsTextInOrder() async throws {
        let parts = pieces(Self.patch, size: 9)
        let body = Self.sse([Self.created] + parts.map(Self.delta) + [Self.completed])
        let transport = transport(host: "stream.test", .init(status: 200, body: body))
        #expect(try await collect(transport) == parts)
        #expect(StubProtocol.request(for: "stream.test")?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test-not-a-key")
    }

    @Test func errorsBecomeOnePlainSentenceWithoutTheKey() async throws {
        func failure(_ host: String, _ reply: StubProtocol.Reply, key: String? = "sk-test-not-a-key") async -> WriterError? {
            do {
                _ = try await collect(transport(host: host, reply, key: key))
                return nil
            } catch {
                return error as? WriterError
            }
        }
        let unauthorized = await failure("401.test", .init(status: 401, body: Data(#"{"error":{"message":"Incorrect API key provided: sk-test***","type":"invalid_request_error","code":"invalid_api_key"}}"#.utf8)))
        #expect(unauthorized == .http(status: 401, code: "invalid_api_key", message: "Incorrect API key provided: sk-test***"))
        #expect(unauthorized?.description == "the key was rejected (401)")
        let missing = await failure("404.test", .init(status: 404, body: Data(#"{"error":{"message":"no such model","type":"invalid_request_error","code":"model_not_found"}}"#.utf8)))
        #expect(missing?.description == "this key cannot use that model (404)")
        let quota = await failure("429.test", .init(status: 429, body: Data(#"{"error":{"message":"You exceeded your current quota","type":"insufficient_quota","code":"insufficient_quota"}}"#.utf8)))
        #expect(quota?.description == "the key has no API credit (429)")
        #expect(await failure("nokey.test", .init(status: 200, body: Data()), key: nil) == .noKey)
        #expect(await failure("blank.test", .init(status: 200, body: Data()), key: "  ") == .noKey)
        #expect(await failure("empty.test", .init(status: 200, body: Self.sse([Self.created, Self.completed]))) == .empty)
        let refused = await failure("refused.test", .init(status: 200, body: Self.sse([("response.refusal.delta", #"{"type":"response.refusal.delta","delta":"I can't help with that"}"#), Self.completed])))
        #expect(refused == .refused("I can't help with that"))
        let failed = await failure("failed.test", .init(status: 200, body: Self.sse([Self.created, ("error", #"{"type":"error","code":"server_error","message":"boom","param":null}"#)])))
        #expect(failed == .http(status: 200, code: "server_error", message: "boom"))
    }

    /// The whole path with no network: a streamed reply through the real transport and the pipeline.
    @MainActor
    @Test func aStreamedReplyDrivesThePipeline() async throws {
        let body = Self.sse([Self.created] + pieces(MarkPipelineTests.upgrade, size: 11).map(Self.delta) + [Self.completed])
        let transport = transport(host: "pipeline.test", .init(status: 200, body: body))
        let (store, toy) = try toyStore()
        let log = EventLog()
        let outcome = await MarkPipeline(store: store, api: toy, transport: transport, timing: .patient, emit: log.record).run(Requests.roll)
        #expect(outcome == .written(by: "gpt-5.6-terra"))
        #expect(store.program.contains("roll into the turnaround"))
        let sent = try #require(StubProtocol.request(for: "pipeline.test"))
        #expect(sent.httpMethod == "POST")
    }
}
