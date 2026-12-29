import Foundation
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
            cached = try? await Product.products(for: productIds).first { $0.type == .autoRenewable }
        }
        return cached.map { StoreProduct(id: $0.id, displayPrice: $0.displayPrice) }
    }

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
