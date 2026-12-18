import Foundation

/// Maps Mistral's billing budget to the Vibe allowance, the API allowance and Vibe's pay-as-you-go switch.
/// Every figure is the provider's own: a share used and a reset date, never an amount worked out here.
enum MistralUsageMapper {
    static func map(budgetBody: Data, subscriptionBody: Data?) throws -> ProviderUsage {
        guard let budget = try? decoder.decode(Budget.self, from: budgetBody),
              budget.vibeBudget?.isValid ?? true, budget.apiBudget?.isValid ?? true else {
            throw ProviderError.invalidResponse
        }
        let vibe = budget.vibeBudget?.nonZero
        let api = budget.apiBudget?.nonZero
        guard vibe != nil || api != nil else {
            throw ProviderError.unavailable("Mistral reports no Vibe or API allowance for this organization.")
        }
        let subscription = subscriptionBody.flatMap { try? decoder.decode(Subscription.self, from: $0) }
        var lines: [MetricLine] = []
        if let vibe {
            lines.append(.percent("Vibe allowance", vibe.usagePercentage, resetsAt: vibe.reset))
        }
        if let api {
            lines.append(.percent("API allowance", api.usagePercentage, resetsAt: api.reset))
        }
        // Like Mistral Vibe, pay-as-you-go only goes with a Vibe allowance.
        if let vibe, let payg = vibe.paygEnabled ?? subscription?.vibePaygEnabled {
            lines.append(.badge(label: "Pay-as-you-go", text: payg ? String(localized: "On") : String(localized: "Off")))
        }
        return ProviderUsage(plan: subscription.map { planTitle($0.planName) }, lines: lines)
    }

    /// Billing names plans as Mistral Vibe does; an unknown one shows as Mistral spells it, in words.
    static func planTitle(_ name: String) -> String {
        let titles = ["FREE": "Free", "INDIVIDUAL": "Pro", "MAX": "Max", "EDU": "Student", "TEAM": "Team"]
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return titles[trimmed.uppercased()] ?? trimmed.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private struct Budget: Decodable {
        let vibeBudget: Allowance?
        let apiBudget: Allowance?
    }

    private struct Allowance: Decodable {
        let usagePercentage: Double
        let initialBudget: Double
        let resetAt: String?
        let paygEnabled: Bool?

        var reset: Date? { resetAt.flatMap(OpenUsageISO8601.date(from:)) }

        var isValid: Bool {
            usagePercentage.isFinite && usagePercentage >= 0 && initialBudget.isFinite && initialBudget >= 0
                && (resetAt == nil || reset != nil)
        }

        /// Like Mistral Vibe, an allowance of zero counts as none.
        var nonZero: Allowance? { initialBudget > 0 ? self : nil }
    }

    private struct Subscription: Decodable {
        let planName: String
        let vibePaygEnabled: Bool?
    }
}
