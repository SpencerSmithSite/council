// The app's side of Council's own server (backend/, a Cloudflare Worker):
// signing in, the account's plan, handing over App Store purchases, deleting
// the account, and syncing. Each method is one request; the shapes are the
// server's routes in backend/src/app.ts, and a change to one is a change to
// both.
//
// Council AI itself is not here: its endpoint speaks OpenAI's chat
// completions, so it is answered by the same code as the Custom provider
// (`CloudBackend`), given the session token as its key.

import Foundation

/// Who is signed in, what their plan includes, and this month's Council AI
/// use: `GET /v1/me`, and the rest of every sign-in's reply.
public struct AccountSummary: Sendable, Equatable, Decodable {
    public struct User: Sendable, Equatable, Decodable {
        public let id: String
        public let email: String?
        public let name: String?
        /// Made by buying on this device without signing in. It can use
        /// Council AI but not sync, which needs the same account on another
        /// device, so it is asked to sign in first.
        public let anonymous: Bool
    }

    public struct Plan: Sendable, Equatable, Decodable {
        public let ai: Bool
        public let sync: Bool
        public let supporter: Bool
        /// Council AI only through a free trial, which has its own,
        /// smaller allowance.
        public let aiTrial: Bool
        /// When the latest subscription runs out, unless it renews.
        public let expiresAt: Date?

        enum CodingKeys: String, CodingKey {
            case ai, sync, supporter
            case aiTrial = "ai_trial"
            case expiresAt = "expires_at"
        }
    }

    /// This month's Council AI, as a share of the allowance rather than a
    /// count: the allowance is set in dollars of AI time, not in questions.
    public struct AIUsage: Sendable, Equatable, Decodable {
        /// "2026-12".
        public let period: String
        public let questions: Int
        /// 0 to 1.
        public let usedFraction: Double
        public let resetsAt: Date

        enum CodingKeys: String, CodingKey {
            case period, questions
            case usedFraction = "used_fraction"
            case resetsAt = "resets_at"
        }
    }

    public let user: User
    public let plan: Plan
    /// Nil without Council AI.
    public let aiUsage: AIUsage?

    enum CodingKeys: String, CodingKey {
        case user, plan
        case aiUsage = "ai_usage"
    }
}

/// A sign-in, or a purchase handed over without one: the session token to
/// keep (in the Keychain) and the account it opens.
public struct AccountSession: Sendable, Equatable {
    /// Nil when the request was made with a session that still stands.
    public let token: String?
    /// True when signing in made a new account.
    public let created: Bool
    public let summary: AccountSummary
}

/// One row of the reader's own data, as sync sends and receives it.
public struct SyncItem: Sendable, Equatable, Codable {
    /// `highlight`, `note`, `bookmark`, `reading_plan`, `conversation` or
    /// `conversation_message` (backend `SYNC_KINDS`).
    public let kind: String
    /// The row's id, the same on every device: letters, digits and `_.:-`,
    /// at most 64.
    public let id: String
    /// When it was last changed, in milliseconds since 1970. The newest
    /// change to a row wins.
    public let updatedAt: Int64
    public let deleted: Bool
    /// The row itself, as JSON; nil once deleted.
    public let data: JSONValue?

    public init(kind: String, id: String, updatedAt: Int64, deleted: Bool = false, data: JSONValue?) {
        self.kind = kind
        self.id = id
        self.updatedAt = updatedAt
        self.deleted = deleted
        self.data = data
    }

    enum CodingKeys: String, CodingKey {
        case kind, id, deleted, data
        case updatedAt = "updated_at"
    }
}

/// What one sync round brings back.
public struct SyncPage: Sendable, Equatable, Decodable {
    /// Every row changed since the cursor sent, this device's own included.
    public let items: [SyncItem]
    /// Send this as `since` next time.
    public let cursor: Int64
    /// More rows are waiting: sync again straight away.
    public let more: Bool
}

/// Any JSON, for the rows sync carries without looking inside.
public enum JSONValue: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

/// Why a request to Council's server failed.
public enum AccountError: Error, Equatable, Sendable {
    /// Council's services haven't launched (`CouncilServices.serviceURL`).
    case notLaunched
    /// The server refused, with its own code (`not_signed_in`,
    /// `subscription_required`, `sign_in_required`,
    /// `monthly_limit_reached`, …) and a sentence fit to show.
    case server(status: Int, code: String, message: String)
    /// The reply wasn't what the server sends.
    case badReply(status: Int)

    /// The server's code, if it gave one.
    public var code: String? {
        if case .server(_, let code, _) = self { return code }
        return nil
    }
}

/// Talks to Council's server. Holds no state: the caller keeps the session
/// token and passes it in.
public struct AccountClient: Sendable {
    public let baseURL: URL
    let transport: any HTTPTransport

    /// Nil before launch (`CouncilServices.isLaunched`).
    public static func live(transport: any HTTPTransport = URLSessionTransport()) -> AccountClient? {
        CouncilServices.serviceURL.map { AccountClient(baseURL: $0, transport: transport) }
    }

    public init(baseURL: URL, transport: any HTTPTransport) {
        self.baseURL = baseURL
        self.transport = transport
    }

    /// The Council AI endpoint, OpenAI-shaped, for `CloudBackend`.
    public var aiBaseURL: URL { baseURL.appending(path: "v1/ai") }

    // MARK: - Signing in

    /// Signs in with the identity token from Sign in with Apple. `name` is
    /// only given by Apple the first time; send it then. With `token` (an
    /// account made by a purchase on this device), that account becomes the
    /// signed-in one rather than a second being made.
    public func signInWithApple(identityToken: String, name: String?, token: String? = nil) async throws -> AccountSession {
        var body: [String: String] = ["identity_token": identityToken]
        if let name, !name.isEmpty { body["name"] = name }
        return try session(try await send("POST", "v1/auth/apple", token: token, json: body))
    }

    /// Signs in with a Google ID token (Android, Windows and Linux; offered
    /// on Apple devices too for an account first made on one of those).
    public func signInWithGoogle(idToken: String, token: String? = nil) async throws -> AccountSession {
        try session(try await send("POST", "v1/auth/google", token: token, json: ["id_token": idToken]))
    }

    /// Ends this session on the server. The account and its data stay.
    public func signOut(token: String) async throws {
        _ = try await send("POST", "v1/auth/sign-out", token: token)
    }

    // MARK: - The account

    public func summary(token: String) async throws -> AccountSummary {
        try decode(AccountSummary.self, try await send("GET", "v1/me", token: token))
    }

    /// Deletes the account and everything synced to it (App Review
    /// guideline 5.1.1(v)). An App Store subscription is the reader's to
    /// cancel with Apple; the server only stops honouring it here.
    public func deleteAccount(token: String) async throws {
        _ = try await send("DELETE", "v1/me", token: token)
    }

    // MARK: - Purchases

    /// Hands a StoreKit 2 transaction (its `jwsRepresentation`) to the
    /// server, which checks Apple's signature and records the plan. Without
    /// `token`, a reader who hasn't signed in gets an account of the
    /// purchase's own, and its token comes back. Throws `sign_in_required`
    /// when the purchase already belongs to an account someone signed in to.
    ///
    /// For a purchase made in Apple's Sandbox, send `AppTransaction.shared`'s
    /// `jwsRepresentation` too, with every renewal as well. It says which
    /// build is running, which is how the server knows Apple's reviewers from
    /// testers (backend/README.md, *Apple's reviewers*). Other purchases
    /// don't need it.
    public func linkPurchase(signedTransaction: String, signedAppTransaction: String? = nil,
                             token: String?) async throws -> AccountSession {
        var body = ["signed_transaction": signedTransaction]
        if let signedAppTransaction { body["signed_app_transaction"] = signedAppTransaction }
        return try session(try await send("POST", "v1/appstore/transactions", token: token, json: body))
    }

    // MARK: - Sync

    /// Sends this device's changes since the last round and gets back
    /// everything changed since `since`. Call again with the new cursor
    /// while `more` is true.
    public func sync(token: String, since: Int64, changes: [SyncItem]) async throws -> SyncPage {
        struct Body: Encodable {
            let since: Int64
            let changes: [SyncItem]
        }
        return try decode(SyncPage.self, try await send("POST", "v1/sync", token: token,
                                                        body: try JSONEncoder().encode(Body(since: since, changes: changes))))
    }

    // MARK: - Plumbing

    private struct Reply {
        let status: Int
        let data: Data
    }

    private func send(_ method: String, _ path: String, token: String?, json: [String: String]) async throws -> Reply {
        try await send(method, path, token: token, body: try JSONEncoder().encode(json))
    }

    private func send(_ method: String, _ path: String, token: String?, body: Data? = nil) async throws -> Reply {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let response = try await transport.send(request)
        let data = try await response.collect()
        guard (200..<300).contains(response.statusCode) else {
            throw Self.error(status: response.statusCode, body: data)
        }
        return Reply(status: response.statusCode, data: data)
    }

    /// The server's errors are OpenAI-shaped, so Council AI's are read by the
    /// cloud backend unchanged: `{"error":{"message":…,"code":…}}`.
    static func error(status: Int, body: Data) -> AccountError {
        struct Envelope: Decodable {
            struct Inner: Decodable {
                let message: String?
                let code: String?
            }
            let error: Inner
        }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: body),
              let code = envelope.error.code
        else { return .badReply(status: status) }
        return .server(status: status, code: code, message: envelope.error.message ?? "")
    }

    private func decode<T: Decodable>(_ type: T.Type, _ reply: Reply) throws -> T {
        do {
            return try Self.decoder.decode(type, from: reply.data)
        } catch {
            throw AccountError.badReply(status: reply.status)
        }
    }

    private func session(_ reply: Reply) throws -> AccountSession {
        struct Extra: Decodable {
            let token: String?
            let created: Bool?
        }
        let extra = try decode(Extra.self, reply)
        return AccountSession(token: extra.token, created: extra.created ?? false,
                              summary: try decode(AccountSummary.self, reply))
    }

    /// Dates come as ISO 8601 with milliseconds (`Date.toISOString`).
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
                return date
            }
            if let date = try? Date(text, strategy: .iso8601) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Not an ISO 8601 date: \(text)"))
        }
        return decoder
    }()
}
