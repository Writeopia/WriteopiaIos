import Foundation
import WrModels
import WrNetwork

/// How this build of the app sells the subscription, chosen by the app target at launch:
/// the App Store build (iPhone, iPad and the Mac App Store) sells it with StoreKit, the Mac build
/// published outside the App Store (target `WriteopiaDirect`, condition `DIRECT_DISTRIBUTION`)
/// with Stripe Checkout in the browser, like the Compose desktop app. Apple's rules forbid
/// showing or linking Stripe in the App Store build, and StoreKit isn't used in the other one.
public enum SalesChannel: String, Sendable {
    case appStore
    case stripe
}

/// Why Stripe Checkout couldn't be opened.
public enum StripeCheckoutError: Error, Equatable {
    /// The account already has a subscription (bought elsewhere): checking it lets the user through.
    case alreadyPremium
    /// The user paid before in `currency`, the only one Stripe takes from them.
    case currencyLocked(String)
    /// The backend couldn't make the page (network, currency not sold, billing down).
    case unavailable
}

/// Stripe Checkout as the paywall of the Direct build uses it; `BillingAPI` in the app, a fake in
/// the tests.
public protocol StripeCheckout: AnyObject {
    /// The prices of the subscription, as Stripe has them, and the currency to show for `languages`.
    func billingPrices(languages: [String]) async throws -> BillingPrices
    /// The Checkout page where the signed-in user subscribes, paying in `currency` (ISO 4217;
    /// nil: the default currency of the price), to open in the browser. Throws a
    /// `StripeCheckoutError`.
    func checkoutURL(currency: String?) async throws -> URL
}

extension BillingAPI: StripeCheckout {}
