import Foundation

/// Mistral's public billing API, read with the organization's API key the way Mistral Vibe reads it.
struct MistralUsageClient: Sendable {
    static let budgetURL = URL(string: "https://api.mistral.ai/v1/billing/budget")!
    static let subscriptionURL = URL(string: "https://api.mistral.ai/v1/billing/subscription")!

    var http: any HTTPClient

    func fetchBudget(apiKey: String) async throws -> HTTPResponse {
        let response = try await get(Self.budgetURL, apiKey: apiKey)
        // The budget needs the organization-usage permission (see_org_inference_usage); a valid key without it gets 403.
        if response.statusCode == 403 {
            throw ProviderError.unavailable(
                "This API key’s Mistral account can’t view the organization’s usage. Use a key from an account that can."
            )
        }
        try ProviderError.requireSuccess(response, kind: .mistral)
        return response
    }

    func fetchSubscription(apiKey: String) async throws -> HTTPResponse {
        try await get(Self.subscriptionURL, apiKey: apiKey)
    }

    private func get(_ url: URL, apiKey: String) async throws -> HTTPResponse {
        try await http.get(url, bearer: apiKey, headers: ["Accept": "application/json"])
    }
}
