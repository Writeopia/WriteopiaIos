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

    /// Who pays the subscription and whether it renews, its day written by the server for
    /// `languages` (most preferred first) in `timeZone` (an IANA id).
    public func billingSubscription(languages: [String], timeZone: String) async throws -> BillingSubscription {
        try await client.get("api/billing/subscription", query: Self.dateQuery(languages, timeZone))
    }

    /// What the user paid with Stripe, newest first, written like `billingSubscription`.
    public func payments(languages: [String], timeZone: String) async throws -> [BillingPayment] {
        let answer: BillingPayments = try await client.get("api/billing/payments", query: Self.dateQuery(languages, timeZone))
        return answer.payments
    }

    /// The Stripe page where the user changes the card, sees the invoices and cancels, to open in
    /// the browser. "app": the page has no link to the web app, where the browser isn't signed in.
    public func portalURL() async throws -> URL {
        struct Body: Encodable { let returnTo: String }
        struct Answer: Decodable { let url: URL }
        let answer: Answer = try await client.send(.post, "api/billing/portal", body: Body(returnTo: "app"))
        return answer.url
    }

    /// An App Store purchase made in this app, by any of its transaction ids: the backend reads
    /// it from Apple and answers the subscription. 409 (`APIError.conflict`) when it belongs to
    /// another account, 400 when it isn't a purchase of the subscription.
    public func confirmAppStorePurchase(transactionId: String) async throws -> SubscriptionStatus {
        struct Body: Encodable { let transactionId: String }
        return try await client.send(.post, "api/billing/app-store/purchase", body: Body(transactionId: transactionId))
    }

    private static func dateQuery(_ languages: [String], _ timeZone: String) -> [URLQueryItem] {
        let zone = URLQueryItem(name: "timeZone", value: timeZone)
        return languages.isEmpty ? [zone] : [URLQueryItem(name: "languages", value: languages.joined(separator: ",")), zone]
    }

    /// The price of the monthly subscription in each currency, as Stripe has it, and the currency
    /// to show for `languages` (the device languages, most preferred first, e.g. "pt-BR"): the
    /// server decides it, so every app shows the same one. Public.
    public func billingPrices(languages: [String]) async throws -> BillingPrices {
        let query = languages.isEmpty ? [] : [URLQueryItem(name: "languages", value: languages.joined(separator: ","))]
        return try await client.get("api/billing/prices", query: query, authenticated: false)
    }
}
