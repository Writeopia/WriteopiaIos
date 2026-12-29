import Foundation
import OSLog
import StoreKit

/// `StoreBilling` with StoreKit 2. Only verified transactions of `productIds` are given; the
/// backend reads every one again from Apple anyway.
public final class AppStoreBilling: StoreBilling {
    private let productIds: Set<String>
    private var cached: Product?

    public init(productIds: Set<String> = [AppStoreProducts.premium]) {
        self.productIds = productIds
    }

    public func product() async -> StoreProduct? {
        if cached == nil {
            cached = await loadProduct()
        }
        return cached.map { StoreProduct(id: $0.id, displayPrice: $0.displayPrice) }
    }

    /// The subscription, or nil when the App Store has none to sell; the paywall then hides the
    /// Subscribe button. Why it's nil is logged: StoreKit answers an unknown product id with an
    /// empty list, not an error, so both cases are told apart.
    private func loadProduct() async -> Product? {
        let ids = productIds.sorted().joined(separator: ", ")
        let products: [Product]
        do {
            products = try await Product.products(for: productIds)
        } catch {
            Self.logger.error("StoreKit couldn't load the products [\(ids, privacy: .public)]: \(String(describing: error), privacy: .public)")
            return nil
        }

        let storefront = await Storefront.current?.countryCode ?? "none"
        guard let subscription = products.first(where: { $0.type == .autoRenewable }) else {
            let found = products.map { "\($0.id) (\($0.type.rawValue))" }.joined(separator: ", ")
            Self.logger.error("StoreKit has no auto-renewable subscription among [\(ids, privacy: .public)]; it returned [\(found, privacy: .public)], storefront \(storefront, privacy: .public)")
            return nil
        }

        Self.logger.info("StoreKit product \(subscription.id, privacy: .public) at \(subscription.displayPrice, privacy: .public), storefront \(storefront, privacy: .public)")
        return subscription
    }

    static let logger = Logger(subsystem: "io.writeopia.WriteopiaNative", category: "storekit")

    public func purchase(_ product: StoreProduct, appAccountToken: UUID?) async -> StorePurchaseResult {
        guard let storeProduct = cached?.id == product.id ? cached : try? await Product.products(for: [product.id]).first else {
            return .failed(String(localized: "The subscription isn't available right now."))
        }

        var options: Set<Product.PurchaseOption> = []
        if let appAccountToken { options.insert(.appAccountToken(appAccountToken)) }

        do {
            switch try await storeProduct.purchase(options: options) {
            case .success(.verified(let transaction)):
                return .purchased(Self.wrap(transaction))
            case .success(.unverified):
                return .failed(String(localized: "The App Store couldn't verify the purchase."))
            case .pending:
                return .pending
            case .userCancelled:
                return .cancelled
            @unknown default:
                return .cancelled
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    public func currentTransactions() async -> [StoreTransaction] {
        var transactions: [StoreTransaction] = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, productIds.contains(transaction.productID) {
                transactions.append(Self.wrap(transaction))
            }
        }
        return transactions
    }

    public func restore() async throws {
        try await AppStore.sync()
    }

    public func updates() -> AsyncStream<StoreTransaction> {
        let productIds = productIds
        return AsyncStream { continuation in
            let task = Task.detached {
                for await result in Transaction.updates {
                    if case .verified(let transaction) = result, productIds.contains(transaction.productID) {
                        continuation.yield(Self.wrap(transaction))
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    nonisolated private static func wrap(_ transaction: Transaction) -> StoreTransaction {
        StoreTransaction(id: String(transaction.id), productId: transaction.productID) {
            await transaction.finish()
        }
    }
}
