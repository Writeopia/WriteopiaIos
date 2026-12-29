import Foundation

/// Who pays the subscription of the signed in user and whether it renews, from
/// `GET /api/billing/subscription`, like `BillingSubscriptionResponse` of the Kotlin models.
public struct BillingSubscription: Decodable, Equatable, Sendable {
    public static let stripe = "stripe"
    public static let googlePlay = "google_play"
    public static let appStore = "app_store"

    /// `stripe`, `googlePlay`, `appStore`, or nil when no subscription pays: free, or premium given by hand.
    public let source: String?
    /// Whether it renews at the end of the period; false once cancelled.
    public let renews: Bool
    /// The day the period paid for ends, written by the server for the languages sent.
    public let periodEndText: String?

    public init(source: String?, renews: Bool, periodEndText: String?) {
        self.source = source
        self.renews = renews
        self.periodEndText = periodEndText
    }
}

/// What the signed in user paid with Stripe, newest first, from `GET /api/billing/payments`.
public struct BillingPayments: Decodable, Equatable, Sendable {
    public let payments: [BillingPayment]

    public init(payments: [BillingPayment]) {
        self.payments = payments
    }
}

public struct BillingPayment: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    /// The amount and the day, written by the server for the languages sent: shown as they are.
    public let amountText: String
    public let paidAtText: String

    public init(id: String, amountText: String, paidAtText: String) {
        self.id = id
        self.amountText = amountText
        self.paidAtText = paidAtText
    }
}
