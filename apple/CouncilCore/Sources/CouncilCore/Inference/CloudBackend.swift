// Port of lib/src/services/inference/cloud_backend.dart.

import Foundation

/// A cloud provider the reader holds their own API key for.
///
/// The raw value is the id the Flutter app stores under `cloud_provider` and
/// uses in its keychain key names, so it must not change.
public enum CloudProvider: String, CaseIterable, Sendable, Identifiable {
    case anthropic
    case openai
    case gemini
    case xai
    /// Any other service that speaks OpenAI's chat completions API (Maple AI,
    /// OpenRouter, Together, LM Studio and the like), at an address the
    /// reader enters. Its address and model are stored separately
    /// (`InferenceSettings.customBaseURL`, `customModel`), since nothing
    /// about them can be known in advance.
    case custom

    public var id: String { rawValue }

    /// `CloudProvider.fromId`: an unknown id is Anthropic.
    public init(id: String) {
        self = CloudProvider(rawValue: id) ?? .anthropic
    }

    /// The name readers know the product by, shown in the picker and in every
    /// message about this provider.
    public var label: String {
        switch self {
        case .anthropic: "Claude"
        case .openai: "ChatGPT"
        case .gemini: "Gemini"
        case .xai: "Grok"
        case .custom: "Custom"
        }
    }

    /// Whether requests and replies take OpenAI's chat completions shape.
    public var isOpenAICompatible: Bool {
        switch self {
        case .openai, .xai, .custom: true
        case .anthropic, .gemini: false
        }
    }

    /// For Gemini, the base the model name and method are appended to.
    public var endpoint: String {
        switch self {
        case .anthropic: "https://api.anthropic.com/v1/messages"
        case .openai: "https://api.openai.com/v1/chat/completions"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/models"
        case .xai: "https://api.x.ai/v1/chat/completions"
        // The reader's own address: see `customEndpoint(_:)`.
        case .custom: ""
        }
    }

    public var defaultModel: String {
        switch self {
        case .anthropic: "claude-opus-4-8"
        case .openai: "gpt-4o"
        case .gemini: "gemini-2.0-flash"
        case .xai: "grok-2-latest"
        case .custom: ""
        }
    }

    /// The models offered in the picker, the default first.
    public var models: [String] {
        switch self {
        case .anthropic: ["claude-opus-4-8", "claude-sonnet-5", "claude-haiku-4-5"]
        case .openai: ["gpt-4o", "gpt-4o-mini"]
        case .gemini: ["gemini-2.0-flash", "gemini-1.5-pro"]
        case .xai: ["grok-2-latest"]
        // Whatever the service lists (`CloudBackend.listModels()`), or a
        // name the reader types.
        case .custom: []
        }
    }

    /// Where the reader goes to create a key, shown in Settings. None for a
    /// custom service: only the reader knows where theirs is.
    public var keyURL: URL? {
        switch self {
        case .anthropic: URL(string: "https://console.anthropic.com/settings/keys")!
        case .openai: URL(string: "https://platform.openai.com/api-keys")!
        case .gemini: URL(string: "https://aistudio.google.com/app/apikey")!
        case .xai: URL(string: "https://console.x.ai")!
        case .custom: nil
        }
    }

    /// The host questions are sent to, named in the privacy disclosure.
    /// Empty for a custom service, whose host is in its address
    /// (`CloudBackend.host`).
    public var host: String {
        URL(string: endpoint)?.host() ?? endpoint
    }

    // MARK: - A custom service's address

    /// The chat completions URL for the address a reader typed, or nil if it
    /// isn't an http(s) address with a host.
    ///
    /// Services document their address in different ways, so all of these
    /// are taken as the same thing: `https://api.example.com/v1`, the same
    /// with a trailing slash, and the full
    /// `https://api.example.com/v1/chat/completions`. Plain http is allowed
    /// for a server on this machine or the local network (Maple's proxy, LM
    /// Studio); App Transport Security refuses it for anything further away.
    ///
    /// A query in the address (some services want `?api-version=…`) stays at
    /// the end, after the part added here. A fragment means nothing to a
    /// server and is dropped.
    public static func customEndpoint(_ base: String) -> URL? {
        customURL(base, adding: "/chat/completions")
    }

    /// The model list URL for the address a reader typed (`GET …/models`).
    public static func customModelsURL(_ base: String) -> URL? {
        customURL(base, adding: "/models")
    }

    /// The server the address names, as `scheme://host:port`, or nil if it
    /// isn't an address. A saved key is only ever sent to the one it was
    /// entered for (`InferenceSettings.moveCustomService`).
    public static func customOrigin(_ base: String) -> String? {
        guard let url = customURL(base, adding: ""), let scheme = url.scheme?.lowercased(), let host = url.host()
        else { return nil }
        return "\(scheme)://\(host.lowercased()):\(url.port ?? (scheme == "https" ? 443 : 80))"
    }

    /// The address with any trailing slashes and `/chat/completions` taken
    /// off (the root that OpenAI's paths hang from), and `added` put on.
    private static func customURL(_ base: String, adding added: String) -> URL? {
        guard var parts = URLComponents(string: DartText.trimmed(base)), let scheme = parts.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = parts.host, !host.isEmpty
        else { return nil }
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        if path.lowercased().hasSuffix("/chat/completions") { path.removeLast("/chat/completions".count) }
        while path.hasSuffix("/") { path.removeLast() }
        parts.percentEncodedPath = path + added
        parts.fragment = nil
        return parts.url
    }
}

/// A cloud model, on the reader's own API key.
///
/// The one kind of backend that sends the question and the retrieved passages
/// off the device, so `isPrivate` is false and `summary` says where they go.
/// There is no SDK involved: each provider's REST API is spoken directly, with
/// its own request shape and its own Server-Sent Events payloads.
public struct CloudBackend: InferenceBackend {
    public let provider: CloudProvider
    public let model: String
    public let apiKey: String
    /// The address the reader entered for a custom service, as they typed it;
    /// empty for the four named providers.
    public let baseURL: String
    let transport: any HTTPTransport
    let firstByteTimeout: Duration
    let idleTimeout: Duration

    public init(provider: CloudProvider, model: String, apiKey: String, baseURL: String = "",
                transport: any HTTPTransport = URLSessionTransport()) {
        self.init(provider: provider, model: model, apiKey: apiKey, baseURL: baseURL, transport: transport,
                  firstByteTimeout: .seconds(60), idleTimeout: .seconds(60))
    }

    /// With the timeouts shortened, for tests.
    init(provider: CloudProvider, model: String, apiKey: String, baseURL: String = "",
         transport: any HTTPTransport, firstByteTimeout: Duration, idleTimeout: Duration) {
        self.provider = provider
        self.model = model
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.transport = transport
        self.firstByteTimeout = firstByteTimeout
        self.idleTimeout = idleTimeout
    }

    /// `cloud`, as Flutter stores the choice; the provider is stored
    /// separately (`InferenceSettings.cloudProvider`).
    public var id: InferenceBackendID { .cloud }
    public var displayName: String { name }

    /// What messages call the service: the provider's product name, or for a
    /// custom service its host ("enclave.trymaple.ai"), which is the one
    /// thing the reader is sure to recognise. "Your provider" until an
    /// address is entered.
    public var name: String {
        guard provider == .custom else { return provider.label }
        return host.isEmpty ? "Your provider" : host
    }

    /// The host questions are sent to, named in the privacy disclosure.
    public var host: String {
        guard provider == .custom else { return provider.host }
        return CloudProvider.customEndpoint(baseURL)?.host() ?? ""
    }

    /// Where questions go, for the privacy line under each choice:
    /// "Claude (api.anthropic.com)", or a custom service's host.
    public var destination: String {
        guard provider == .custom else { return "\(provider.label) (\(provider.host))" }
        return host.isEmpty ? "the provider you set up" : host
    }

    public var summary: String {
        guard provider == .custom else {
            return "Uses your own \(provider.label) API key. Questions and the retrieved passages are sent to "
                + "\(provider.host), where \(provider.label)'s own privacy policy and data-retention terms apply — "
                + "not this app's. Council cannot control how long they keep your questions or what they do with them."
        }
        let destination = host.isEmpty ? "the provider you set up" : host
        return "Uses an OpenAI-compatible service you set up. Questions and the retrieved passages are sent to "
            + "\(destination), where that provider's own privacy policy and data-retention terms apply — not "
            + "this app's. Council cannot control how long they keep your questions or what they do with them."
    }

    /// Explicitly not private: this is the one backend that leaves the device.
    public var isPrivate: Bool { false }

    /// Cloud models have very large context windows, so retrieval can be far
    /// more generous here than with an on-device model. A custom service gets
    /// less: it may be a smaller open model, or a server on this machine with
    /// a short context, which would refuse or silently cut a 60,000-character
    /// prompt.
    public var contextBudgetChars: Int { provider == .custom ? 24000 : 60000 }

    /// Available when a key is saved; no request is made, so a wrong key shows
    /// up on the first question as the provider's own rejection.
    ///
    /// A custom service needs an address and a model instead, and its key is
    /// optional: a server on this machine (LM Studio, say) may not ask for one.
    public func checkStatus() async -> BackendStatus {
        if provider == .custom {
            if CloudProvider.customEndpoint(baseURL) == nil {
                return .unavailable("No address for your OpenAI-compatible provider. Add one in Settings.")
            }
            if DartText.trimmed(model).isEmpty {
                return .unavailable("No model chosen for \(name). Choose one in Settings.")
            }
            return .available(DartText.trimmed(apiKey).isEmpty ? "Using \(name)" : "Using your \(name) key")
        }
        if DartText.trimmed(apiKey).isEmpty {
            return .unavailable("No \(provider.label) API key saved. Add one in Settings.")
        }
        return .available("Using your \(provider.label) key")
    }

    /// The fixed list for a named provider; for a custom service, what it
    /// lists (none if it can't be reached).
    public func availableModels() async -> [String] {
        guard provider == .custom else { return provider.models }
        return (try? await listModels()) ?? []
    }

    /// A custom service's models, from `GET …/models` (OpenAI's
    /// `{"data":[{"id":…}]}`), sorted. Throws an `InferenceError` that says
    /// what went wrong, for Settings' connection test. Ten seconds.
    public func listModels() async throws -> [String] {
        guard let url = CloudProvider.customModelsURL(baseURL) else {
            throw InferenceError("Enter an address starting with http:// or https://, such as "
                + "https://api.example.com/v1.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        if !DartText.trimmed(apiKey).isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.timeoutInterval = 10
        let finished = request
        let name = name
        let model = model
        let result: (Int, Data)?
        do {
            result = try await withTimeLimit(.seconds(10)) { [transport] in
                let response = try await transport.send(finished)
                return (response.statusCode, try await response.collect())
            }
        } catch {
            throw InferenceError("Could not reach \(name). Check the address and your connection.")
        }
        guard let result else {
            throw InferenceError("\(name) did not respond within ten seconds.")
        }
        let (status, body) = result
        if status == 404 {
            throw InferenceError("Nothing was found at that address. Check it ends where the service's API "
                + "begins (often /v1).")
        }
        guard status == 200 else {
            throw InferenceError(Self.describeError(name: name, model: model, status: status,
                                                    body: String(decoding: body, as: UTF8.self)))
        }
        guard let entries = (try? OrderedJSON.parse(body))?["data"]?.arrayValue else {
            throw InferenceError("\(name) answered, but not with an OpenAI-style model list. Check the address "
                + "ends where the service's API begins (often /v1).")
        }
        return entries.compactMap { $0["id"]?.stringValue }.filter { !$0.isEmpty }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Streams the answer.
    ///
    /// Two time limits, each a minute. Neither had a bound once, and the
    /// failure was worse than a slow request: a network that completes the
    /// handshake and then swallows the request (a captive portal, a proxy
    /// holding the connection) left the request waiting forever, and the chat
    /// screen, which clears its loading state only when the stream ends, sat
    /// spinning with the composer disabled until the app was killed.
    ///
    /// - Until the provider starts answering (the response headers).
    /// - Between pieces of the answer. This bounds inactivity, not length: an
    ///   answer may take as long as it likes so long as it is still arriving.
    ///   All four providers send keep-alive events during a pause, so a minute
    ///   of silence is a stalled connection, not a model thinking.
    ///
    /// A non-200 reply becomes an `InferenceError` with the provider's own
    /// message when it sends one (almost always more useful than a status
    /// code), otherwise a sentence for the status. The error body gets a
    /// minute of its own; if it doesn't come, the status alone is described.
    ///
    /// A custom service's answer has reasoning removed, as Ollama's has: the
    /// open models such services host (DeepSeek R1, Qwen 3) may think out
    /// loud in `<think>` markers. The named providers never do.
    public func generate(prompt: String, system: String?) -> AsyncThrowingStream<String, any Error> {
        guard provider == .custom else { return rawStream(prompt: prompt, system: system) }
        guard CloudProvider.customEndpoint(baseURL) != nil else {
            return AsyncThrowingStream { $0.finish(throwing: InferenceError(
                "No address for your OpenAI-compatible provider. Add one in Settings.")) }
        }
        return ReasoningFilter.strip(rawStream(prompt: prompt, system: system))
    }

    private func rawStream(prompt: String, system: String?) -> AsyncThrowingStream<String, any Error> {
        let request = makeRequest(prompt: prompt, system: system)
        let transport = transport
        let provider = provider
        let name = name
        let model = model
        let firstByte = firstByteTimeout
        let idle = idleTimeout
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let response = try await withTimeLimit(firstByte, { try await transport.send(request) })
                    else {
                        throw InferenceError("\(name) did not respond within a minute. Check your "
                            + "connection and try again.")
                    }
                    guard response.statusCode == 200 else {
                        let body = try await withTimeLimit(firstByte) { try await response.collect() } ?? Data()
                        throw InferenceError(Self.describeError(
                            name: name, model: model, status: response.statusCode,
                            body: String(decoding: body, as: UTF8.self)))
                    }
                    // The headers are in, so the idle allowance applies from
                    // the start of the body.
                    let watchdog = Watchdog(first: idle, idle: idle)
                    try await watchdog.run(timeout: { _ in
                        InferenceError("The answer from \(name) stopped arriving partway through. "
                            + "Check your connection and ask again.")
                    }) {
                        var lines = LineAssembler()
                        for try await chunk in response.body {
                            watchdog.touch()
                            for line in lines.feed(chunk) {
                                if let text = try Self.sseText(line, provider: provider, name: name) { continuation.yield(text) }
                            }
                        }
                        if let tail = lines.finish(), let text = try Self.sseText(tail, provider: provider, name: name) {
                            continuation.yield(text)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Requests

    func makeRequest(prompt: String, system: String?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // What package:http sends for a JSON string body.
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        switch provider {
        case .anthropic:
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .openai, .xai:
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        case .custom:
            // Optional: a server on this machine may not ask for one.
            if !DartText.trimmed(apiKey).isEmpty {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
        case .gemini:
            // Never in the address, where Google's examples put it: addresses
            // end up in error messages and logs, and a key has no business in
            // either.
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        }
        request.httpBody = Data(body(prompt: prompt, system: system).dartEncoded.utf8)
        // Longer than both of ours, so that URLSession's own idle timeout
        // (60 s by default) never fires first with a vaguer error.
        request.timeoutInterval = 300
        return request
    }

    var url: URL {
        if provider == .custom {
            // `generate` refuses an invalid address before it gets here; the
            // placeholder only keeps this non-optional.
            return CloudProvider.customEndpoint(baseURL) ?? URL(string: "http://invalid.invalid")!
        }
        guard provider == .gemini else { return URL(string: provider.endpoint)! }
        // Gemini puts the model in the path.
        let path = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        return URL(string: "\(provider.endpoint)/\(path):streamGenerateContent?alt=sse")
            ?? URL(string: provider.endpoint)!
    }

    /// The request body, key for key as Dart's `_body` writes it.
    func body(prompt: String, system: String?) -> OrderedJSON {
        switch provider {
        case .anthropic:
            var members: [(key: String, value: OrderedJSON)] = [
                ("model", .string(model)),
                // Required by the Messages API, unlike the OpenAI-shaped
                // providers.
                ("max_tokens", .int(4096)),
            ]
            if let system { members.append(("system", .string(system))) }
            members.append(("messages", .array([.object([("role", .string("user")), ("content", .string(prompt))])])))
            members.append(("stream", .bool(true)))
            // Deliberately no temperature, top_p or top_k: current Claude
            // models reject sampling parameters with a 400.
            return .object(members)

        case .openai, .xai, .custom:
            var messages: [OrderedJSON] = []
            if let system { messages.append(.object([("role", .string("system")), ("content", .string(system))])) }
            messages.append(.object([("role", .string("user")), ("content", .string(prompt))]))
            return .object([("model", .string(model)), ("messages", .array(messages)), ("stream", .bool(true))])

        case .gemini:
            var members: [(key: String, value: OrderedJSON)] = []
            if let system {
                members.append(("systemInstruction", .object([("parts", .array([.object([("text", .string(system))])]))])))
            }
            members.append(("contents", .array([.object([
                ("role", .string("user")),
                ("parts", .array([.object([("text", .string(prompt))])])),
            ])])))
            return .object(members)
        }
    }

    // MARK: - Responses

    /// The answer text in one line of a Server-Sent Events stream, if any.
    ///
    /// As in Dart: only `data:` lines count (the line and the payload are
    /// trimmed), `[DONE]` and empty payloads are skipped, and a payload that
    /// isn't JSON (a keep-alive, a comment) is ignored. Payloads of an
    /// unexpected shape are ignored too, where Dart would throw a type error
    /// and end the answer with it.
    ///
    /// One deliberate difference: an error event (Anthropic's
    /// `{"type":"error","error":{…}}`, or any payload with an `error`
    /// object, which is how the OpenAI-shaped APIs and Gemini report a failure
    /// after the reply has started) throws an `InferenceError` with the
    /// provider's message. Dart ignores these, so an answer cut off by an
    /// overloaded server is stored as if it were complete.
    static func sseText(_ line: String, provider: CloudProvider, name: String? = nil) throws -> String? {
        let trimmed = DartText.trimmed(line)
        guard DartText.hasPrefix(trimmed, "data:") else { return nil }
        let payload = DartText.trimmed(String(trimmed.dropFirst(5)))
        guard !payload.isEmpty, payload != "[DONE]", let data = OrderedJSON.parse(payload) else { return nil }
        if let message = errorMessage(in: data) {
            throw InferenceError("\(name ?? provider.label): \(message)")
        }
        let text: String?
        switch provider {
        case .anthropic:
            guard data["type"]?.stringValue == "content_block_delta",
                  let delta = data["delta"], delta["type"]?.stringValue == "text_delta"
            else { return nil }
            text = delta["text"]?.stringValue
        case .openai, .xai, .custom:
            text = data["choices"]?.arrayValue?.first?["delta"]?["content"]?.stringValue
        case .gemini:
            text = data["candidates"]?.arrayValue?.first?["content"]?["parts"]?.arrayValue?.first?["text"]?.stringValue
        }
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    /// The message of an error event, if `payload` is one.
    private static func errorMessage(in payload: OrderedJSON) -> String? {
        guard let error = payload["error"] else { return nil }
        if let text = error.stringValue, !text.isEmpty { return text }
        if payload["type"]?.stringValue == "error" || error.isObject {
            let message = error["message"]?.stringValue
            return (message?.isEmpty == false) ? message : "the request failed partway through."
        }
        return nil
    }

    /// Dart's `_describeError`: the provider's own message when the body
    /// carries one (`error.message`, or a top-level `message`), otherwise a
    /// sentence for the status.
    static func describeError(provider: CloudProvider, model: String, status: Int, body: String) -> String {
        describeError(name: provider.label, model: model, status: status, body: body)
    }

    static func describeError(name: String, model: String, status: Int, body: String) -> String {
        if let decoded = OrderedJSON.parse(body), decoded.isObject {
            // `error` may be the message itself, as some OpenAI-shaped APIs send it. Dart
            // reads `decoded['error']?['message']`, which throws a type error
            // on a string, so that reply reached the reader as a type error.
            let message = decoded["error"]?["message"]?.stringValue ?? decoded["error"]?.stringValue
                ?? decoded["message"]?.stringValue
            if let message, !message.isEmpty { return "\(name): \(message)" }
        }
        switch status {
        case 401, 403: return "\(name) rejected the API key. Check it in Settings."
        case 404: return "\(name) does not recognise the model \"\(model)\"."
        case 429: return "\(name) rate limit reached. Try again shortly."
        default: return "\(name) request failed (HTTP \(status))."
        }
    }
}
