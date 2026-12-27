// Covers Account/CouncilPlans.swift and Account/AccountClient.swift against
// replies in the shape backend/src/app.ts sends. Nothing here touches a
// network.

import Foundation
import Testing
@testable import CouncilCore

struct CouncilPlansTests {
    @Test func productIDsMatchTheServer() {
        // backend/src/config.ts `PRODUCTS`, in full.
        #expect(Set(CouncilPlan.allProductIDs) == [
            "site.spencersmith.council.ai.monthly", "site.spencersmith.council.ai.yearly",
            "site.spencersmith.council.sync.monthly", "site.spencersmith.council.sync.yearly",
            "site.spencersmith.council.both.monthly", "site.spencersmith.council.both.yearly",
            "site.spencersmith.council.supporter.monthly", "site.spencersmith.council.supporter.yearly",
        ])
        #expect(CouncilTip.allProductIDs == [
            "site.spencersmith.council.tip.small", "site.spencersmith.council.tip.medium",
            "site.spencersmith.council.tip.large",
        ])
    }

    @Test func productIDsReadBack() {
        for plan in CouncilPlan.allCases {
            for period in BillingPeriod.allCases {
                #expect(CouncilPlan(productID: plan.productID(period)) == plan)
            }
        }
        #expect(CouncilPlan(productID: "site.spencersmith.council.tip.small") == nil)
        #expect(CouncilPlan(productID: "site.spencersmith.council.ai") == nil)
        #expect(CouncilPlan(productID: "site.spencersmith.council.ai.weekly") == nil)
        #expect(CouncilPlan(productID: "com.example.ai.monthly") == nil)
    }

    @Test func whatEachPlanIncludes() {
        #expect(CouncilPlan.both.includesAI && CouncilPlan.both.includesSync)
        #expect(CouncilPlan.ai.includesAI && !CouncilPlan.ai.includesSync)
        #expect(!CouncilPlan.sync.includesAI && CouncilPlan.sync.includesSync)
        #expect(!CouncilPlan.supporter.includesAI && !CouncilPlan.supporter.includesSync)
        #expect(CouncilPlan.allCases.filter(\.hasFreeTrial) == [.both, .ai])
    }

    @Test func notLaunchedYet() {
        // Flip this test with `CouncilServices.serviceURL` at launch.
        #expect(!CouncilServices.isLaunched)
        #expect(AccountClient.live() == nil)
    }
}

struct AccountClientTests {
    static let base = URL(string: "https://council.example/")!

    static let summaryJSON = """
        "user":{"id":"u1","email":"reader@example.com","name":"A Reader","anonymous":false},
        "plan":{"ai":true,"sync":true,"supporter":false,"ai_trial":false,"expires_at":"2027-01-13T15:22:00.000Z"},
        "ai_usage":{"period":"2026-12","questions":12,"used_fraction":0.0192,"resets_at":"2027-01-01T00:00:00.000Z"}
        """

    @Test func signInWithAppleSendsTheTokenAndReadsTheAccount() async throws {
        let transport = FakeTransport(.body(#"{"token":"cs_abc","created":true,"# + Self.summaryJSON + "}"))
        let client = AccountClient(baseURL: Self.base, transport: transport)

        let session = try await client.signInWithApple(identityToken: "apple-jwt", name: "A Reader")

        #expect(session.token == "cs_abc")
        #expect(session.created)
        #expect(session.summary.user.email == "reader@example.com")
        #expect(session.summary.plan.ai && session.summary.plan.sync)
        #expect(session.summary.plan.expiresAt == Date(timeIntervalSince1970: 1_799_853_720))
        #expect(session.summary.aiUsage?.questions == 12)
        #expect(session.summary.aiUsage?.resetsAt == Date(timeIntervalSince1970: 1_798_761_600))

        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://council.example/v1/auth/apple")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try JSONDecoder().decode([String: String].self, from: Data(request.bodyText.utf8))
        #expect(body == ["identity_token": "apple-jwt", "name": "A Reader"])
    }

    @Test func anExistingSessionIsSentSoThePurchaseAccountIsKept() async throws {
        let transport = FakeTransport(.body(#"{"token":"cs_new","created":false,"# + Self.summaryJSON + "}"))
        let client = AccountClient(baseURL: Self.base, transport: transport)

        _ = try await client.signInWithApple(identityToken: "apple-jwt", name: nil, token: "cs_old")

        let request = try #require(transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer cs_old")
        #expect(!request.bodyText.contains("name"))
    }

    @Test func summaryWithoutCouncilAI() async throws {
        let transport = FakeTransport(.body("""
            {"user":{"id":"u2","email":null,"name":null,"anonymous":true},
             "plan":{"ai":false,"sync":false,"supporter":true,"ai_trial":false,"expires_at":null},
             "ai_usage":null}
            """))
        let client = AccountClient(baseURL: Self.base, transport: transport)

        let summary = try await client.summary(token: "cs_abc")

        #expect(summary.user.anonymous)
        #expect(summary.plan.supporter)
        #expect(summary.plan.expiresAt == nil)
        #expect(summary.aiUsage == nil)
        #expect(transport.requests.first?.httpMethod == "GET")
        #expect(transport.requests.first?.url?.path() == "/v1/me")
    }

    @Test func theServersErrorsKeepTheirCode() async throws {
        let transport = FakeTransport(.body(
            #"{"error":{"message":"This subscription belongs to a Council account. Sign in to use it.","type":"invalid_request_error","code":"sign_in_required"}}"#,
            status: 409))
        let client = AccountClient(baseURL: Self.base, transport: transport)

        await #expect(throws: AccountError.server(
            status: 409, code: "sign_in_required",
            message: "This subscription belongs to a Council account. Sign in to use it.")) {
            _ = try await client.linkPurchase(signedTransaction: "jws", token: nil)
        }
        let body = try JSONDecoder().decode([String: String].self, from: Data(try #require(transport.requests.first).bodyText.utf8))
        #expect(body == ["signed_transaction": "jws"])
    }

    @Test func aPracticePurchaseCanSayWhichBuildMadeIt() async throws {
        let transport = FakeTransport(.body("<html>502</html>", status: 502))
        let client = AccountClient(baseURL: Self.base, transport: transport)
        _ = try? await client.linkPurchase(signedTransaction: "jws", signedAppTransaction: "app-jws", token: nil)
        let body = try JSONDecoder().decode([String: String].self, from: Data(try #require(transport.requests.first).bodyText.utf8))
        #expect(body == ["signed_transaction": "jws", "signed_app_transaction": "app-jws"])
    }

    @Test func anUnreadableReplyIsABadReply() async {
        let client = AccountClient(baseURL: Self.base, transport: FakeTransport(.body("<html>502</html>", status: 502)))
        await #expect(throws: AccountError.badReply(status: 502)) {
            _ = try await client.summary(token: "cs_abc")
        }
        let garbled = AccountClient(baseURL: Self.base, transport: FakeTransport(.body(#"{"user":1}"#)))
        await #expect(throws: AccountError.badReply(status: 200)) {
            _ = try await garbled.summary(token: "cs_abc")
        }
    }

    @Test func deleteAndSignOut() async throws {
        let transport = FakeTransport(.body(#"{"ok":true}"#))
        let client = AccountClient(baseURL: Self.base, transport: transport)

        try await client.signOut(token: "cs_abc")
        try await client.deleteAccount(token: "cs_abc")

        #expect(transport.requests.map { "\($0.httpMethod ?? "") \($0.url?.path() ?? "")" }
            == ["POST /v1/auth/sign-out", "DELETE /v1/me"])
        #expect(transport.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer cs_abc" })
    }

    @Test func syncSendsChangesAndReadsThePage() async throws {
        let transport = FakeTransport(.body("""
            {"items":[
              {"kind":"note","id":"n-1","updated_at":1765640000000,"deleted":false,"data":{"title":"Grace","tags":["a",1,true,null]}},
              {"kind":"bookmark","id":"b-1","updated_at":1765640000001,"deleted":true,"data":null}
            ],"cursor":42,"more":true}
            """))
        let client = AccountClient(baseURL: Self.base, transport: transport)

        let page = try await client.sync(token: "cs_abc", since: 7, changes: [
            SyncItem(kind: "note", id: "n-1", updatedAt: 1_765_640_000_000, data: .object(["title": .string("Grace")])),
            SyncItem(kind: "bookmark", id: "b-1", updatedAt: 1_765_640_000_001, deleted: true, data: nil),
        ])

        #expect(page.cursor == 42)
        #expect(page.more)
        #expect(page.items[0].data == .object([
            "title": .string("Grace"),
            "tags": .array([.string("a"), .number(1), .bool(true), .null]),
        ]))
        #expect(page.items[1].deleted && page.items[1].data == nil)

        let request = try #require(transport.requests.first)
        #expect(request.url?.path() == "/v1/sync")
        let sent = try JSONSerialization.jsonObject(with: Data(request.bodyText.utf8)) as? [String: Any]
        #expect(sent?["since"] as? Int == 7)
        let changes = sent?["changes"] as? [[String: Any]]
        #expect(changes?.count == 2)
        #expect(changes?[0]["updated_at"] as? Int64 == 1_765_640_000_000)
        #expect(changes?[1]["deleted"] as? Bool == true)
    }

    @Test func councilAIUsesTheOpenAIPathUnderV1AI() {
        let client = AccountClient(baseURL: Self.base, transport: FakeTransport(.body("")))
        #expect(client.aiBaseURL.absoluteString == "https://council.example/v1/ai")
    }
}
