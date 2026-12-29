import Foundation

/// The subscriptions made in App Store Connect. The backend accepts only these
/// (`AppStoreConfig.DEFAULT_PRODUCT_ID`), and a product id can never be renamed or reused.
public enum AppStoreProducts {
    /// The monthly auto-renewable subscription of the group "Writeopia Premium".
    public static let premium = "writeopia_premium_monthly"
}

/// The monthly subscription as the App Store sells it to this Apple ID.
nonisolated public struct StoreProduct: Equatable, Sendable {
    public let id: String
    /// The price as the App Store writes it for the user ("R$ 24,90").
    public let displayPrice: String

    public init(id: String, displayPrice: String) {
        self.id = id
        self.displayPrice = displayPrice
    }
}

/// A transaction of the subscription, verified by StoreKit. [finish] once the backend answered
/// for good: StoreKit gives an unfinished one again at every launch.
nonisolated public struct StoreTransaction: Sendable {
    public let id: String
    public let productId: String
    private let finishing: @Sendable () async -> Void

    public init(id: String, productId: String, finish: @escaping @Sendable () async -> Void = {}) {
        self.id = id
        self.productId = productId
        self.finishing = finish
    }

    public func finish() async {
        await finishing()
    }
}

nonisolated public enum StorePurchaseResult: Sendable {
    case purchased(StoreTransaction)
    /// Waiting for an approval (Ask to Buy) or a payment: it arrives later in `updates()`.
    case pending
    /// The user closed the App Store's sheet. Nothing to report.
    case cancelled
    case failed(String)
}

/// The App Store as the paywall uses it, like `StoreBilling` of the Compose app (Google Play
/// there): `AppStoreBilling` with StoreKit 2 in the app, a fake in the tests.
public protocol StoreBilling: AnyObject {
    /// The subscription; nil when the App Store has none to sell (not set up yet, or no network).
    func product() async -> StoreProduct?
    /// Buys the subscription for the Writeopia user `appAccountToken` (their id), which the
    /// backend requires the purchase to carry.
    func purchase(_ product: StoreProduct, appAccountToken: UUID?) async -> StorePurchaseResult
    /// The subscriptions this Apple ID has now.
    func currentTransactions() async -> [StoreTransaction]
    /// "Restore purchases": asks the App Store again for the purchases of this Apple ID. May ask
    /// the user to sign in to the App Store.
    func restore() async throws
    /// The transactions that arrive outside a purchase: renewals, Ask to Buy approved, bought on
    /// another device, refunds, and those left unfinished at the last launch.
    func updates() -> AsyncStream<StoreTransaction>
}
