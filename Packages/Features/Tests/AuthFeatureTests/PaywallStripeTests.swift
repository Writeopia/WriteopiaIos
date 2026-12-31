import Foundation
import Testing
@testable import AuthFeature
import WrBilling
import WrModels
import WrNetwork
import WrSession
import WrStorage

private let loginJson = #"{"accessToken":"a","refreshToken":"r","writeopiaUser":{"id":"u1","email":"ana@writeopia.io","name":"Ana","tier":"FREE"},"enabled":true}"#
private let pageURL = URL(string: "https://checkout.stripe.com/c/pay/cs_1")!

/// Stripe Checkout of the paywall tests: answers each `checkoutURL` with the next of `answers`.
private final class FakeStripe: StripeCheckout {
    var prices = BillingPrices(
        defaultCurrency: "USD",
        suggestedCurrency: "BRL",
        prices: [
            BillingPrice(currency: "BRL", monthlyAmountCents: 2490, formatted: "R$ 24,90"),
            BillingPrice(currency: "EUR", monthlyAmountCents: 500, formatted: "€5.00"),
        ]
    )
    var answers: [Result<URL, StripeCheckoutError>] = [.success(pageURL)]
    private(set) var currencies: [String?] = []
    /// Runs when a page is asked for: lets the test have the backend change meanwhile.
    var onCheckout: () -> Void = {}

    func billingPrices(languages: [String]) async throws -> BillingPrices { prices }

    func checkoutURL(currency: String?) async throws -> URL {
        currencies.append(currency)
        onCheckout()
        let answer = answers.count > 1 ? answers.removeFirst() : answers[0]
        return try answer.get()
    }
}

/// The paywall of the Mac build sold outside the App Store (features/macdirect.md): Stripe's
/// price, Checkout in the browser, then waiting for the payment. Like `PaywallViewModelTest` of
/// the Compose app for the desktop.
@Suite struct PaywallStripeTests {
    private let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!

    private func paywall(
        stripe: FakeStripe,
        interval: Duration = .milliseconds(10),
        wait: Duration = .seconds(5)
    ) async -> (PaywallViewModel, AppSession, StubTransport) {
        let transport = StubTransport([
            "/api/auth/login": (200, loginJson),
            "/api/auth/subscription": (200, freeJson),
            "/api/billing/prices": (200, pricesJson),
        ])
        let session = AppSession(
            baseURL: testBaseURL,
            tokenStore: InMemoryTokenStore(),
            preferences: Preferences(defaults: defaults),
            transport: transport,
            salesChannel: .stripe
        )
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
            stripe: stripe
        )
        let viewModel = PaywallViewModel(
            session: session,
            dependencies: dependencies,
            languages: ["pt-BR"],
            paymentCheckInterval: interval,
            paymentWait: wait
        )
        await viewModel.start()
        return (viewModel, session, transport)
    }

    @Test func stripeSellsTheSubscriptionAtTheServersPrice() async {
        let (viewModel, session, _) = await paywall(stripe: FakeStripe())

        #expect(session.phase == .paywall)
        #expect(viewModel.sellsWithStripe)
        #expect(viewModel.canBuy)
        // No App Store here: nothing to restore.
        #expect(!viewModel.canSubscribe)
        #expect(viewModel.monthlyPrice == "R$ 24,90")
    }

    @Test func theAppStoreAndStripeAreNeverBoth() {
        let session = AppSession(baseURL: testBaseURL, tokenStore: InMemoryTokenStore(), preferences: Preferences(defaults: defaults))
        let base = AuthDependencies(session)
        let dependencies = AuthDependencies(
            authAPI: base.authAPI,
            billingAPI: base.billingAPI,
            workspacesAPI: base.workspacesAPI,
            workspaceInterviewAPI: base.workspaceInterviewAPI,
            workspaceInterviews: base.workspaceInterviews,
            appStore: AppStorePurchases(store: NoStore(), api: session.billingAPI),
            stripe: FakeStripe()
        )

        #expect(dependencies.stripe == nil)
    }

    @Test func checkoutOpensInTheCurrencyShownThenGoesOnOncePaid() async {
        let stripe = FakeStripe()
        let (viewModel, session, transport) = await paywall(stripe: stripe)
        var opened: [URL] = []
        stripe.onCheckout = { transport.routes["/api/auth/subscription"] = (200, premiumJson) }

        await viewModel.subscribeWithStripe { opened.append($0); return true }

        #expect(stripe.currencies == ["BRL"])
        #expect(opened == [pageURL])
        #expect(viewModel.checkoutOpened)
        await waitUntil { session.phase == .chooseWorkspace }
        #expect(session.phase == .chooseWorkspace)
    }

    @Test func aLockedCurrencyIsShownAndPaidIn() async {
        let stripe = FakeStripe()
        stripe.answers = [.failure(.currencyLocked("EUR")), .success(pageURL)]
        let (viewModel, _, _) = await paywall(stripe: stripe, wait: .zero)

        await viewModel.subscribeWithStripe { _ in true }

        #expect(stripe.currencies == ["BRL", "EUR"])
        #expect(viewModel.monthlyPrice == "€5.00")
        #expect(viewModel.checkoutOpened)
        #expect(!viewModel.checkoutFailed)
    }

    @Test func alreadyPremiumChecksAndGoesOn() async {
        let stripe = FakeStripe()
        stripe.answers = [.failure(.alreadyPremium)]
        let (viewModel, session, transport) = await paywall(stripe: stripe)
        transport.routes["/api/auth/subscription"] = (200, premiumJson)
        var opened = 0

        await viewModel.subscribeWithStripe { _ in opened += 1; return true }

        #expect(opened == 0)
        #expect(session.phase == .chooseWorkspace)
    }

    @Test func aPageThatCantBeHadIsSaid() async {
        let stripe = FakeStripe()
        stripe.answers = [.failure(.unavailable)]
        let (viewModel, session, _) = await paywall(stripe: stripe)

        await viewModel.subscribeWithStripe { _ in true }

        #expect(viewModel.checkoutFailed)
        #expect(!viewModel.checkoutOpened)
        #expect(session.phase == .paywall)

        // Checking again clears it.
        await viewModel.check()
        #expect(!viewModel.checkoutFailed)
    }

    @Test func noBrowserIsSaid() async {
        let (viewModel, _, _) = await paywall(stripe: FakeStripe())

        await viewModel.subscribeWithStripe { _ in false }

        #expect(viewModel.checkoutFailed)
        #expect(!viewModel.checkoutOpened)
    }

    @Test func theWaitEndsAfterAWhileWithoutAPayment() async {
        let (viewModel, session, _) = await paywall(stripe: FakeStripe(), interval: .milliseconds(5), wait: .milliseconds(20))

        await viewModel.subscribeWithStripe { _ in true }
        #expect(viewModel.checkoutOpened)

        await waitUntil { !viewModel.checkoutOpened }
        #expect(!viewModel.checkoutOpened)
        #expect(session.phase == .paywall)
    }

    @Test func comingBackToTheAppChecksAtOnce() async {
        let (viewModel, session, transport) = await paywall(stripe: FakeStripe(), interval: .seconds(60))
        await viewModel.subscribeWithStripe { _ in true }
        transport.routes["/api/auth/subscription"] = (200, premiumJson)

        await viewModel.becameActive()

        #expect(session.phase == .chooseWorkspace)
    }

    @Test func theStripeBuildNeverAsksTheAppStore() async {
        let (_, session, _) = await paywall(stripe: FakeStripe())

        session.listenToAppStore()

        #expect(session.salesChannel == .stripe)
    }
}

/// An App Store with nothing to sell.
private final class NoStore: StoreBilling {
    func product() async -> StoreProduct? { nil }
    func purchase(_ product: StoreProduct, appAccountToken: UUID?) async -> StorePurchaseResult { .cancelled }
    func currentTransactions() async -> [StoreTransaction] { [] }
    func restore() async throws {}
    func updates() -> AsyncStream<StoreTransaction> { AsyncStream { $0.finish() } }
}

/// Waits up to 2 s for `condition`, letting the paywall's background checks run.
private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<200 where !condition() {
        try? await Task.sleep(for: .milliseconds(10))
    }
}
