import Foundation
import Testing
@testable import AuthFeature
import WrBilling
import WrModels
import WrNetwork
import WrSession
import WrStorage

private let userId = "3f2c8a1e-5b6d-4c7e-9f10-1a2b3c4d5e6f"
private let loginJson = #"{"accessToken":"a","refreshToken":"r","writeopiaUser":{"id":"\#(userId)","email":"ana@writeopia.io","name":"Ana","tier":"FREE"},"enabled":true}"#

/// The App Store of the paywall tests: sells the subscription unless `product` is nil, and answers
/// each purchase with `result`.
private final class FakeStore: StoreBilling {
    var product: StoreProduct? = StoreProduct(id: AppStoreProducts.premium, displayPrice: "R$ 27,90")
    var result: StorePurchaseResult = .cancelled
    var current: [StoreTransaction] = []
    var restored = 0
    private(set) var tokens: [UUID?] = []
    /// Runs when a purchase is made: lets the test have the backend change meanwhile.
    var onPurchase: () -> Void = {}

    func product() async -> StoreProduct? { product }
    func purchase(_ product: StoreProduct, appAccountToken: UUID?) async -> StorePurchaseResult {
        tokens.append(appAccountToken)
        onPurchase()
        return result
    }
    func currentTransactions() async -> [StoreTransaction] { current }
    func restore() async throws { restored += 1 }
    func updates() -> AsyncStream<StoreTransaction> { AsyncStream { $0.finish() } }
}

@Suite struct PaywallAppStoreTests {
    private let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!

    private func paywall(store: FakeStore) async -> (PaywallViewModel, AppSession, StubTransport) {
        let transport = StubTransport([
            "/api/auth/login": (200, loginJson),
            "/api/auth/subscription": (200, freeJson),
            "/api/billing/prices": (200, pricesJson),
            "/api/billing/app-store/purchase": (200, premiumJson),
        ])
        let session = AppSession(baseURL: testBaseURL, tokenStore: InMemoryTokenStore(), preferences: Preferences(defaults: defaults), transport: transport)
        session.chooseOnlineSpace()
        let login = LoginViewModel(session: session, dependencies: AuthDependencies(session))
        login.email = "ana@writeopia.io"
        login.password = "secret"
        await login.logIn()

        let base = AuthDependencies(session)
        let dependencies = AuthDependencies(
            authAPI: base.authAPI,
            billingAPI: base.billingAPI,
            workspacesAPI: base.workspacesAPI,
            workspaceInterviewAPI: base.workspaceInterviewAPI,
            workspaceInterviews: base.workspaceInterviews,
            appStore: AppStorePurchases(store: store, api: session.billingAPI)
        )
        let viewModel = PaywallViewModel(session: session, dependencies: dependencies)
        await viewModel.start()
        return (viewModel, session, transport)
    }

    @Test func theAppStoreSellsTheSubscriptionAtItsOwnPrice() async {
        let (viewModel, session, _) = await paywall(store: FakeStore())

        #expect(session.phase == .paywall)
        #expect(viewModel.canSubscribe)
        #expect(viewModel.monthlyPrice == "R$ 27,90")
    }

    @Test func withoutTheProductNoPriceIsShown() async {
        let store = FakeStore()
        store.product = nil
        let (viewModel, _, transport) = await paywall(store: store)

        #expect(!viewModel.canSubscribe)
        // Not the Stripe price of the web, which can differ from the App Store's.
        #expect(viewModel.monthlyPrice == nil)
        #expect(!transport.paths.contains("/api/billing/prices"))
    }

    @Test func aPurchaseIsReportedForTheUserAndGoesOn() async {
        let store = FakeStore()
        store.result = .purchased(StoreTransaction(id: "2000000812345678", productId: AppStoreProducts.premium))
        let (viewModel, session, transport) = await paywall(store: store)
        store.onPurchase = { transport.routes["/api/auth/subscription"] = (200, premiumJson) }

        await viewModel.subscribe()

        #expect(store.tokens == [UUID(uuidString: userId)])
        let index = transport.paths.lastIndex(of: "/api/billing/app-store/purchase")
        #expect(index != nil)
        #expect(index.map { transport.bodies[$0] } == #"{"transactionId":"2000000812345678"}"#)
        #expect(session.phase == .chooseWorkspace)
        #expect(viewModel.purchaseMessage == nil)
    }

    @Test func aPurchaseOfAnotherAccountIsSaid() async {
        let store = FakeStore()
        store.result = .purchased(StoreTransaction(id: "1", productId: AppStoreProducts.premium))
        let (viewModel, session, transport) = await paywall(store: store)
        transport.routes["/api/billing/app-store/purchase"] = (409, "The purchase belongs to another account")

        await viewModel.subscribe()

        #expect(viewModel.purchaseMessage == .ownedElsewhere)
        #expect(session.phase == .paywall)
    }

    @Test func aPurchaseTheBackendCantConfirmYetIsSaid() async {
        let store = FakeStore()
        store.result = .purchased(StoreTransaction(id: "1", productId: AppStoreProducts.premium))
        let (viewModel, _, transport) = await paywall(store: store)
        transport.routes["/api/billing/app-store/purchase"] = (503, "The App Store could not be reached")

        await viewModel.subscribe()

        #expect(viewModel.purchaseMessage == .notConfirmedYet)
    }

    @Test func aCancelledPurchaseSaysNothingAndAPendingOneWaits() async {
        let store = FakeStore()
        let (viewModel, _, transport) = await paywall(store: store)

        await viewModel.subscribe()
        #expect(viewModel.purchaseMessage == nil)
        #expect(!transport.paths.contains("/api/billing/app-store/purchase"))

        store.result = .pending
        await viewModel.subscribe()
        #expect(viewModel.purchaseMessage == .pending)
    }

    @Test func checkingAgainReportsWhatTheAppleIdBought() async {
        let store = FakeStore()
        let (viewModel, session, transport) = await paywall(store: store)
        store.current = [StoreTransaction(id: "bought-before", productId: AppStoreProducts.premium)]
        transport.routes["/api/auth/subscription"] = (200, premiumJson)

        await viewModel.check()

        #expect(transport.bodies.contains(#"{"transactionId":"bought-before"}"#))
        #expect(session.phase == .chooseWorkspace)
    }

    @Test func restoringAsksTheAppStoreThenChecks() async {
        let store = FakeStore()
        let (viewModel, _, _) = await paywall(store: store)

        await viewModel.restore()

        #expect(store.restored == 1)
        #expect(viewModel.stillNotPremium)
    }
}
