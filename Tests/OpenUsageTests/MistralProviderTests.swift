import XCTest
@testable import OpenUsage

/// `/v1/billing/budget` and `/v1/billing/subscription`, shaped as Mistral Vibe's own billing tests record them.
enum MistralFixtures {
    static let budget = #"""
    {"vibe_budget":{"usage_percentage":42.5,"initial_budget":300.0,"currency":"EUR",
    "reset_at":"2026-11-01T00:00:00Z","payg_enabled":false},
    "api_budget":{"usage_percentage":3.0,"initial_budget":50.0,"currency":"EUR","reset_at":"2026-11-01T00:00:00Z"}}
    """#
    static let subscription = #"{"plan_name":"INDIVIDUAL","vibe_payg_enabled":false,"payg_enabled":true}"#

    static func account(budget: String = budget, subscription: String = subscription) -> @Sendable (HTTPRequest) -> HTTPResponse {
        { request in
            switch request.url.path() {
            case "/v1/billing/budget": .json(budget)
            case "/v1/billing/subscription": .json(subscription)
            default: .status(404)
            }
        }
    }
}

@MainActor
final class MistralProviderTests: XCTestCase {
    private static let now = ISO8601DateFormatter().date(from: "2026-10-20T11:00:00Z")!
    private static let reset = ISO8601DateFormatter().date(from: "2026-11-01T00:00:00Z")!

    private func runtime(_ handler: @escaping @Sendable (HTTPRequest) async throws -> HTTPResponse) throws
        -> (AccountProviderRuntime, RoutingHTTPClient) {
        let http = RoutingHTTPClient(handler: handler)
        return (try AccountProviderRuntime.forTesting(.mistral, credential: .apiKey("mistral-key"), http: http, now: { Self.now }), http)
    }

    private func shownRows(_ snapshot: ProviderSnapshot, _ runtime: AccountProviderRuntime) -> [String] {
        runtime.widgetDescriptors.filter { snapshot.line(label: $0.metricLabel) != nil }.map(\.key)
    }

    private func percent(_ snapshot: ProviderSnapshot, _ label: String) -> (used: Double, resetsAt: Date?)? {
        guard case .progress(_, let used, 100, .percent, let resetsAt, _) = snapshot.line(label: label) else { return nil }
        return (used, resetsAt)
    }

    private func badge(_ snapshot: ProviderSnapshot, _ label: String) -> String? {
        guard case .badge(_, let text) = snapshot.line(label: label) else { return nil }
        return text
    }

    func testShowsVibeAllowanceAPIAllowancePayAsYouGoAndPlan() async throws {
        let (runtime, http) = try runtime(MistralFixtures.account())

        let snapshot = try await runtime.readSnapshot(using: .apiKey("mistral-key"))

        XCTAssertEqual(shownRows(snapshot, runtime), ["vibe", "api", "payAsYouGo"])
        XCTAssertEqual(snapshot.plan, "Pro")
        let vibe = try XCTUnwrap(percent(snapshot, "Vibe allowance"))
        XCTAssertEqual(vibe.used, 42.5, accuracy: 0.001)
        XCTAssertEqual(vibe.resetsAt, Self.reset)
        let api = try XCTUnwrap(percent(snapshot, "API allowance"))
        XCTAssertEqual(api.used, 3, accuracy: 0.001)
        XCTAssertEqual(api.resetsAt, Self.reset)
        XCTAssertEqual(badge(snapshot, "Pay-as-you-go"), "Off")
        XCTAssertEqual(http.requests.map { $0.headers["Authorization"] }, ["Bearer mistral-key", "Bearer mistral-key"])
        XCTAssertTrue(http.requests.allSatisfy { $0.url.host() == "api.mistral.ai" })
    }

    /// Like Mistral Vibe, a Vibe allowance of zero counts as none, and pay-as-you-go only goes with one.
    func testAZeroVibeAllowanceHidesItAndPayAsYouGo() async throws {
        let budget = #"""
        {"vibe_budget":{"usage_percentage":0,"initial_budget":0,"reset_at":"2026-11-01T00:00:00Z","payg_enabled":true},
        "api_budget":{"usage_percentage":3.0,"initial_budget":50.0,"reset_at":"2026-11-01T00:00:00Z"}}
        """#
        let (runtime, _) = try runtime(MistralFixtures.account(budget: budget))

        let snapshot = try await runtime.readSnapshot(using: .apiKey("mistral-key"))

        XCTAssertEqual(shownRows(snapshot, runtime), ["api"])
    }

    func testPayAsYouGoFallsBackToTheSubscriptionWhenTheBudgetLeavesItOut() async throws {
        let budget = #"{"vibe_budget":{"usage_percentage":97,"initial_budget":300,"reset_at":"2026-11-01T00:00:00Z"}}"#
        let subscription = #"{"plan_name":"TEAM","vibe_payg_enabled":true}"#
        let (runtime, _) = try runtime(MistralFixtures.account(budget: budget, subscription: subscription))

        let snapshot = try await runtime.readSnapshot(using: .apiKey("mistral-key"))

        XCTAssertEqual(shownRows(snapshot, runtime), ["vibe", "payAsYouGo"])
        XCTAssertEqual(badge(snapshot, "Pay-as-you-go"), "On")
        XCTAssertEqual(snapshot.plan, "Team")
    }

    func testAnOrganizationWithNoAllowanceSaysSo() async throws {
        let (runtime, _) = try runtime(MistralFixtures.account(budget: #"{"vibe_budget":null,"api_budget":null}"#))

        do {
            _ = try await runtime.readSnapshot(using: .apiKey("mistral-key"))
            XCTFail("expected an error")
        } catch let error as ProviderError {
            XCTAssertEqual(error, .unavailable("Mistral reports no Vibe or API allowance for this organization."))
        }
    }

    func testARefusedKeyAndAKeyWithoutUsageAccessSayWhatToDo() async throws {
        let cases: [(Int, ProviderError)] = [
            (401, .keyRejected("Mistral rejected the API key.")),
            (403, .unavailable("This API key’s Mistral account can’t view the organization’s usage. Use a key from an account that can."))
        ]
        for (status, expected) in cases {
            let (runtime, _) = try runtime { _ in .json(#"{"detail":"denied"}"#, status: status) }
            do {
                _ = try await runtime.readSnapshot(using: .apiKey("mistral-key"))
                XCTFail("expected an error for HTTP \(status)")
            } catch let error as ProviderError {
                XCTAssertEqual(error, expected, "HTTP \(status)")
            }
        }
    }

    func testAFailedPlanReadKeepsTheAllowancesAndThePlanIsReadOnceAnHour() async throws {
        let (runtime, http) = try runtime { request in
            request.url.path() == "/v1/billing/budget" ? .json(MistralFixtures.budget) : .status(500)
        }

        let first = try await runtime.readSnapshot(using: .apiKey("mistral-key"))
        let second = try await runtime.readSnapshot(using: .apiKey("mistral-key"))

        XCTAssertNil(first.plan)
        XCTAssertEqual(shownRows(second, runtime), ["vibe", "api", "payAsYouGo"])
        XCTAssertEqual(http.requests.map { $0.url.path() }, ["/v1/billing/budget", "/v1/billing/subscription", "/v1/billing/budget"])
    }

    func testAMalformedBudgetIsAnInvalidResponseNotZeroUsage() async throws {
        let budgets = [
            #"{"vibe_budget":{"usage_percentage":"high","initial_budget":300}}"#,
            #"{"vibe_budget":{"initial_budget":300}}"#,
            #"{"vibe_budget":{"usage_percentage":-5,"initial_budget":300}}"#,
            #"{"api_budget":{"usage_percentage":5,"initial_budget":-1}}"#,
            #"{"vibe_budget":{"usage_percentage":5,"initial_budget":300,"reset_at":"next month"}}"#,
            "<html>"
        ]
        for budget in budgets {
            let (runtime, _) = try runtime(MistralFixtures.account(budget: budget))
            do {
                _ = try await runtime.readSnapshot(using: .apiKey("mistral-key"))
                XCTFail("expected an error for \(budget)")
            } catch let error as ProviderError {
                XCTAssertEqual(error, .invalidResponse, budget)
            }
        }
    }

    func testAddingAnAccountTakesAPastedKeyThatCanReadUsage() async throws {
        let method = try XCTUnwrap(ProviderKind.mistral.authMethods.first)
        XCTAssertTrue(ProviderLoginCatalog.login(for: .mistral, method: method, organization: "", domain: .github) is APIKeyLogin)

        let added = try await login(" mistral-key ", http: RoutingHTTPClient(handler: MistralFixtures.account()))

        XCTAssertEqual(added.label, "Mistral")
        XCTAssertEqual(added.credential, .apiKey("mistral-key"))
    }

    func testAddingAnAccountRefusesAKeyThatCantViewUsage() async throws {
        let http = RoutingHTTPClient { _ in .json(#"{"detail":"forbidden"}"#, status: 403) }
        do {
            _ = try await login("member-key", http: http)
            XCTFail("expected the key to be refused")
        } catch let error as ProviderError {
            XCTAssertEqual(error, .unavailable(
                "This API key’s Mistral account can’t view the organization’s usage. Use a key from an account that can."
            ))
        }
    }

    private func login(_ key: String, http: RoutingHTTPClient) async throws -> (label: String, credential: AccountCredential) {
        let (input, continuation) = AsyncStream.makeStream(of: String.self)
        continuation.yield(key)
        continuation.finish()
        return try await APIKeyLogin(kind: .mistral, http: http).login(prompt: { _ in }, pastedCode: input)
    }
}
