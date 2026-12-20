import Foundation

// W2 over the OpenAI Responses API, streamed with URLSession and no SDK.
//
// Request and events as documented at developers.openai.com/api (reference: Responses, "create" and "streaming
// events"; checked Dec 12 2026) and as the official `openai` package reads them:
//   POST {endpoint}  Authorization: Bearer <key>  Content-Type: application/json
//   {"model", "instructions", "input": [{"role", "content"}], "reasoning": {"effort"}, "max_output_tokens",
//    "store": false, "stream": true}
// The reply is server-sent events. Each `data:` line is one JSON object whose `type` names the event:
//   response.output_text.delta  {"delta": "..."}            the text, piece by piece
//   response.refusal.delta      {"delta": "..."}
//   response.completed | response.incomplete | response.failed  {"response": {status, model, error,
//                                                                 incomplete_details: {reason}, usage}}
//   usage: {input_tokens, input_tokens_details: {cached_tokens}, output_tokens,
//           output_tokens_details: {reasoning_tokens}}
//
// Prompt caching (guide "Prompt caching", checked Dec 13 2026) is automatic for GPT-5.6 and later once the
// prompt is 1,024 tokens or longer, and needs no parameter; `usage.input_tokens_details.cached_tokens` says
// how much of a request was read from it. `max_output_tokens` counts reasoning tokens too.
//   error                       {"code", "message", "param"}
// An HTTP error has the body {"error": {"message", "type", "code"}}.
//
// The key is asked for at each call and is never stored here, logged or put in an error.

/// One event of a Responses stream, as far as a writer cares.
public enum ResponsesStreamEvent: Sendable, Equatable {
    case text(String)
    case refusal(String)
    case completed(model: String?, usage: WriterUsage? = nil)
    case incomplete(reason: String)
    case failed(code: String?, message: String)
    /// `[DONE]`, should a server send it.
    case done
    /// An event that carries no text (created, in progress, reasoning items, part boundaries).
    case other(String)

    /// Reads one line of the event stream. Only `data:` lines carry anything; every other line gives nil.
    public static func parse(line: String) -> ResponsesStreamEvent? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return .done }
        guard let object = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
              let type = object["type"] as? String else { return nil }
        let response = object["response"] as? [String: Any]
        switch type {
        case "response.output_text.delta":
            return .text(object["delta"] as? String ?? "")
        case "response.refusal.delta":
            return .refusal(object["delta"] as? String ?? "")
        case "response.completed":
            return .completed(model: response?["model"] as? String, usage: usage(in: response))
        case "response.incomplete":
            let details = response?["incomplete_details"] as? [String: Any]
            return .incomplete(reason: details?["reason"] as? String ?? "incomplete")
        case "response.failed":
            let error = response?["error"] as? [String: Any]
            return .failed(code: error?["code"] as? String, message: error?["message"] as? String ?? "the response failed")
        case "error":
            return .failed(code: object["code"] as? String, message: object["message"] as? String ?? "error")
        default:
            return .other(type)
        }
    }
}

extension ResponsesStreamEvent {
    static func usage(in response: [String: Any]?) -> WriterUsage? {
        guard let usage = response?["usage"] as? [String: Any], let input = usage["input_tokens"] as? Int else { return nil }
        return WriterUsage(input: input, cached: (usage["input_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int ?? 0,
                           output: usage["output_tokens"] as? Int ?? 0,
                           reasoning: (usage["output_tokens_details"] as? [String: Any])?["reasoning_tokens"] as? Int ?? 0)
    }
}

/// The cloud writer: OpenAI's Responses API, streamed. The key is asked for at each call and is never stored
/// here; with no key, a call fails and the template's reading stays.
public struct OpenAIResponsesTransport: ModelTransport {
    /// The Responses API endpoint.
    public static let defaultEndpoint = URL(string: "https://api.openai.com/v1/responses")!
    /// The model used unless another is set.
    public static let defaultModel = "gpt-5.6-terra"

    /// The model to call.
    public var model: String
    /// `reasoning.effort`: "low" by default. Which values a model takes depends on the model.
    public var effort: String
    /// Where requests go.
    public var endpoint: URL
    /// The most a reply may hold, unless a request sets its own.
    public var maxOutputTokens: Int
    /// Told what each finished reply cost, when the provider says. For measuring; never the key or the text.
    public var onUsage: (@Sendable (WriterUsage) -> Void)?
    /// Asked at each call. Return nil when no key is saved.
    private let apiKey: @Sendable () -> String?
    private let session: URLSession

    /// A transport for `model`. `apiKey` is called at each request: return nil when there is no key. With no
    /// `session`, an ephemeral one with a 30-second request timeout is used.
    public init(model: String = OpenAIResponsesTransport.defaultModel, effort: String = "low",
                endpoint: URL = OpenAIResponsesTransport.defaultEndpoint, maxOutputTokens: Int = 8000,
                session: URLSession? = nil, apiKey: @escaping @Sendable () -> String?) {
        self.model = model
        self.effort = effort
        self.endpoint = endpoint
        self.maxOutputTokens = maxOutputTokens
        self.apiKey = apiKey
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 30
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    /// The model's name, shown as the patch's author.
    public var modelName: String { model }

    /// The JSON body for a request. Public so its shape can be tested without a network.
    public func body(for request: WriterRequest) -> [String: Any] {
        var body: [String: Any] = [
            "model": model,
            "instructions": request.system,
            "input": request.turns.map { ["role": $0.role.rawValue, "content": $0.text] },
            "max_output_tokens": request.maxOutputTokens ?? maxOutputTokens,
            "store": false,
            "stream": true,
        ]
        let effort = request.effort ?? effort
        if !effort.isEmpty { body["reasoning"] = ["effort": effort] }
        return body
    }

    func urlRequest(for request: WriterRequest, key: String) throws -> URLRequest {
        var out = URLRequest(url: endpoint)
        out.httpMethod = "POST"
        out.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        out.setValue("application/json", forHTTPHeaderField: "Content-Type")
        out.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        out.httpBody = try JSONSerialization.data(withJSONObject: body(for: request))
        return out
    }

    public func stream(_ request: WriterRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let key = apiKey()?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
                        throw WriterError.noKey
                    }
                    let (bytes, response) = try await session.bytes(for: try urlRequest(for: request, key: key))
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        var data = Data()
                        for try await byte in bytes {
                            data.append(byte)
                            if data.count > 16_384 { break }
                        }
                        throw Self.httpError(status: status, body: data)
                    }
                    var wroteText = false
                    var refusal = ""
                    events: for try await line in bytes.lines {
                        switch ResponsesStreamEvent.parse(line: line) {
                        case .text(let delta):
                            if !delta.isEmpty {
                                wroteText = true
                                continuation.yield(delta)
                            }
                        case .refusal(let delta):
                            refusal += delta
                        case .completed(_, let usage):
                            if let usage { onUsage?(usage) }
                            break events
                        case .done:
                            break events
                        case .incomplete(let reason):
                            if reason == "content_filter" { throw WriterError.refused(reason) }
                            if !wroteText { throw WriterError.incomplete(reason) }
                            break events
                        case .failed(let code, let message):
                            throw WriterError.http(status: 200, code: code, message: message)
                        case .other, nil:
                            break
                        }
                    }
                    if !wroteText {
                        throw refusal.isEmpty ? WriterError.empty : WriterError.refused(String(refusal.prefix(120)))
                    }
                    continuation.finish()
                } catch let error as WriterError {
                    continuation.finish(throwing: error)
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    continuation.finish(throwing: WriterError.network((error as? URLError).map { "\($0.code.rawValue)" } ?? "\(type(of: error))"))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// An HTTP error, from the `{"error": {...}}` body.
    static func httpError(status: Int, body: Data) -> WriterError {
        let error = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["error"] as? [String: Any]
        let code = error?["code"] as? String ?? error?["type"] as? String
        return .http(status: status, code: code, message: String((error?["message"] as? String ?? "no message").prefix(200)))
    }
}

/// Which writer to call. A value, so settings can keep it and a new provider is one more case here.
public struct WriterConfiguration: Sendable, Equatable, Codable {
    /// A provider the settings can offer.
    public struct Provider: Sendable, Equatable, Identifiable {
        public var id: String
        /// The provider's name, as shown.
        public var name: String
        /// The model chosen until the performer picks another.
        public var defaultModel: String
        /// Models offered in settings. Any other model name can be typed.
        public var models: [String]
        /// The effort words its models take, least first.
        public var efforts: [String]
    }

    /// OpenAI, through `OpenAIResponsesTransport`.
    public static let openAI = Provider(id: "openai", name: "OpenAI", defaultModel: OpenAIResponsesTransport.defaultModel,
                                        models: ["gpt-5.6-terra", "gpt-5.6-sol", "gpt-6.1-terra"],
                                        efforts: ["none", "low", "medium", "high"])
    /// Every provider a transport exists for.
    public static let providers: [Provider] = [openAI]

    /// The provider's `id`.
    public var provider: String
    /// The model's name.
    public var model: String
    /// How hard the model is asked to think about a mark, in the provider's word.
    public var effort: String

    /// The effort a written word's panel is asked at: the least this provider's models take ("none"). The panel
    /// is short and its rules are tight, and the performer is watching the word while it is written.
    public var wordEffort: String { Self.providers.first { $0.id == provider }?.efforts.first ?? effort }
    /// The most a word's reply may hold. Only with no thinking: a provider counts thinking against the limit.
    public var wordMaxOutputTokens: Int? { wordEffort == "none" ? 600 : nil }

    /// A configuration: OpenAI's default model at low effort unless given.
    public init(provider: String = WriterConfiguration.openAI.id, model: String = WriterConfiguration.openAI.defaultModel, effort: String = "low") {
        self.provider = provider
        self.model = model
        self.effort = effort
    }

    /// The transport for this configuration, or nil for a provider nothing here can call.
    public func transport(apiKey: @escaping @Sendable () -> String?) -> (any ModelTransport)? {
        switch provider {
        case Self.openAI.id: OpenAIResponsesTransport(model: model, effort: effort, apiKey: apiKey)
        default: nil
        }
    }
}
