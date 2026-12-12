import Foundation
import WrModels
import WrNetwork

/// The subscription of the signed in user and the prices of the plan, like `core/billing` of
/// the Compose app.
public final class BillingAPI {
    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    /// Whether the signed in user is premium. The source of truth for the paywall after signing
    /// in, rather than the tier of the login answer.
    public func subscription() async throws -> SubscriptionStatus {
        try await client.get("api/auth/subscription")
    }

    /// The price of the monthly subscription in each currency, as Stripe has it, and the currency
    /// to show for `languages` (the device languages, most preferred first, e.g. "pt-BR"): the
    /// server decides it, so every app shows the same one. Public.
    public func billingPrices(languages: [String]) async throws -> BillingPrices {
        let query = languages.isEmpty ? [] : [URLQueryItem(name: "languages", value: languages.joined(separator: ","))]
        return try await client.get("api/billing/prices", query: query, authenticated: false)
    }
}
