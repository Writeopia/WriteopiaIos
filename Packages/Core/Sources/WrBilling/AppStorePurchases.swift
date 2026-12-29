import Foundation
import WrModels
import WrNetwork

/// The part of `BillingAPI` that reports App Store purchases; the tests have their own.
public protocol AppStorePurchaseReporting: AnyObject {
    func confirmAppStorePurchase(transactionId: String) async throws -> SubscriptionStatus
}

extension BillingAPI: AppStorePurchaseReporting {}

/// Reports the App Store transactions to the backend, like the Compose app does with its Google
/// Play purchases: after a purchase, when the paywall opens, on "check again" and "restore
/// purchases", and for every transaction StoreKit gives outside a purchase (`listen`). The
/// backend reads each one from Apple; reporting one twice changes nothing.
public final class AppStorePurchases {
    public enum Report: Equatable, Sendable {
        /// Recorded; the user's subscription after it.
        case confirmed(SubscriptionStatus)
        /// Bought for, or already claimed by, another Writeopia account.
        case ownedElsewhere
        /// Not a purchase of the subscription for the backend.
        case invalid
    }

    public let store: any StoreBilling
    private let api: any AppStorePurchaseReporting

    public init(store: any StoreBilling, api: any AppStorePurchaseReporting) {
        self.store = store
        self.api = api
    }

    /// Reports [transaction] and finishes it once the backend answered for good. Left unfinished
    /// when the backend can't be reached or the user isn't signed in (the error is thrown), so
    /// StoreKit gives it again at the next launch.
    public func report(_ transaction: StoreTransaction) async throws -> Report {
        let report: Report
        do {
            report = .confirmed(try await api.confirmAppStorePurchase(transactionId: transaction.id))
        } catch APIError.conflict {
            report = .ownedElsewhere
        } catch APIError.badRequest {
            report = .invalid
        }
        await transaction.finish()
        return report
    }

    /// Reports every subscription this Apple ID has now: a purchase the app couldn't report
    /// (closed before, offline). Answers the last subscription the backend confirmed; nil when
    /// none was, or none could be reported.
    @discardableResult
    public func reportCurrent() async -> SubscriptionStatus? {
        var last: SubscriptionStatus?
        for transaction in await store.currentTransactions() {
            if case .confirmed(let status)? = try? await report(transaction) {
                last = status
            }
        }
        return last
    }

    /// Reports each transaction StoreKit gives outside a purchase, as long as the task runs (the
    /// app's lifetime). [confirmed] is told each subscription the backend answered.
    public func listen(confirmed: @escaping (SubscriptionStatus) async -> Void) async {
        for await transaction in store.updates() {
            if case .confirmed(let status)? = try? await report(transaction) {
                await confirmed(status)
            }
        }
    }
}
