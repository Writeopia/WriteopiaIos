import Foundation
import Testing
import WrBilling
import WrModels
@testable import WrNetwork
import WrStorage

/// The transactions finished, in order.
@MainActor final class FinishedTransactions {
    var ids: [String] = []
}

/// The App Store in memory: the transactions are what the test puts there.
final class FakeStoreBilling: StoreBilling {
    var current: [StoreTransaction] = []
    var updateStream: [StoreTransaction] = []

    func product() async -> StoreProduct? { StoreProduct(id: AppStoreProducts.premium, displayPrice: "$4.99") }
    func purchase(_ product: StoreProduct, appAccountToken: UUID?) async -> StorePurchaseResult { .cancelled }
    func currentTransactions() async -> [StoreTransaction] { current }
    func restore() async throws {}
    func updates() -> AsyncStream<StoreTransaction> {
        let transactions = updateStream
        return AsyncStream { continuation in
            transactions.forEach { continuation.yield($0) }
            continuation.finish()
        }
    }
}

@Suite struct AppStorePurchasesTests {
    private let baseURL = URL(string: "https://example.com")!

    private func api(_ handlers: [StubTransport.Handler]) -> (BillingAPI, StubTransport) {
        let transport = StubTransport(handlers)
        let client = APIClient(transport: transport, tokenStore: InMemoryTokenStore(accessToken: "abc"), baseURL: baseURL)
        return (BillingAPI(client: client), transport)
    }

    private func transaction(_ id: String, _ finished: FinishedTransactions) -> StoreTransaction {
        StoreTransaction(id: id, productId: AppStoreProducts.premium) {
            await MainActor.run { finished.ids.append(id) }
        }
    }

    @Test func aPurchaseIsReportedByItsTransactionId() async throws {
        let (billing, transport) = api([{ _ in (200, #"{"premium":true,"tier":"PREMIUM"}"#) }])

        let status = try await billing.confirmAppStorePurchase(transactionId: "2000000812345678")

        #expect(status == SubscriptionStatus(premium: true, tier: "PREMIUM"))
        let request = transport.requests[0]
        #expect(request.url?.path() == "/api/billing/app-store/purchase")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer abc")
        let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: String]
        #expect(body == ["transactionId": "2000000812345678"])
    }

    @Test func aTransactionIsFinishedOnceTheBackendAnsweredForGood() async throws {
        let finished = FinishedTransactions()
        let (billing, _) = api([
            { _ in (200, #"{"premium":true,"tier":"PREMIUM"}"#) },
            { _ in (409, "The purchase belongs to another account") },
            { _ in (400, "Not a purchase of the subscription") },
        ])
        let purchases = AppStorePurchases(store: FakeStoreBilling(), api: billing)

        #expect(try await purchases.report(transaction("1", finished)) == .confirmed(SubscriptionStatus(premium: true, tier: "PREMIUM")))
        #expect(try await purchases.report(transaction("2", finished)) == .ownedElsewhere)
        #expect(try await purchases.report(transaction("3", finished)) == .invalid)
        #expect(finished.ids == ["1", "2", "3"])
    }

    @Test func aTransactionTheBackendCouldNotTakeStaysUnfinished() async {
        let finished = FinishedTransactions()
        let (billing, _) = api([{ _ in (503, "The App Store could not be reached") }])
        let purchases = AppStorePurchases(store: FakeStoreBilling(), api: billing)

        await #expect(throws: (any Error).self) {
            _ = try await purchases.report(transaction("1", finished))
        }
        #expect(finished.ids.isEmpty)
    }

    @Test func theCurrentSubscriptionsAreReportedAndTheLastConfirmedAnswered() async {
        let finished = FinishedTransactions()
        let store = FakeStoreBilling()
        store.current = [transaction("a", finished), transaction("b", finished)]
        let (billing, transport) = api([
            { _ in (409, "Another account") },
            { _ in (200, #"{"premium":true,"tier":"PREMIUM"}"#) },
        ])

        let status = await AppStorePurchases(store: store, api: billing).reportCurrent()

        #expect(status == SubscriptionStatus(premium: true, tier: "PREMIUM"))
        #expect(transport.requests.count == 2)
    }

    @Test func theUpdatesAreReportedAndTheConfirmedOnesTold() async {
        let finished = FinishedTransactions()
        let store = FakeStoreBilling()
        store.updateStream = [transaction("renewal", finished)]
        let (billing, _) = api([{ _ in (200, #"{"premium":true,"tier":"PREMIUM"}"#) }])
        var told: [SubscriptionStatus] = []

        await AppStorePurchases(store: store, api: billing).listen { told.append($0) }

        #expect(told == [SubscriptionStatus(premium: true, tier: "PREMIUM")])
        #expect(finished.ids == ["renewal"])
    }
}
