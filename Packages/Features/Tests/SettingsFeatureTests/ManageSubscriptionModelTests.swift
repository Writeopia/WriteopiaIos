import Foundation
import Testing
@testable import SettingsFeature
import WrModels
import WrNetwork

private final class FakeBilling: SubscriptionManaging {
    var subscription: Result<BillingSubscription, APIError>
    var paid: Result<[BillingPayment], APIError> = .success([])
    var portal: Result<URL, APIError> = .success(URL(string: "https://billing.stripe.com/1")!)
    private(set) var reads = 0

    init(_ subscription: Result<BillingSubscription, APIError>) {
        self.subscription = subscription
    }

    func billingSubscription(languages: [String], timeZone: String) async throws -> BillingSubscription {
        reads += 1
        return try subscription.get()
    }

    func payments(languages: [String], timeZone: String) async throws -> [BillingPayment] { try paid.get() }

    func portalURL() async throws -> URL { try portal.get() }
}

@Suite struct ManageSubscriptionModelTests {
    private let renewing = BillingSubscription(source: "stripe", renews: true, periodEndText: "January 15, 2027")
    private let cancelled = BillingSubscription(source: "stripe", renews: false, periodEndText: "January 15, 2027")

    @Test func aFreeAccountShowsNothingOnceRead() async {
        let model = ManageSubscriptionModel(source: FakeBilling(.success(BillingSubscription(source: nil, renews: false, periodEndText: nil))))
        #expect(model.isVisible)

        await model.load()

        #expect(!model.isVisible)
    }

    @Test func anAppStoreSubscriptionIsToldAndReadAgainAfterTheAppStore() async {
        let billing = FakeBilling(.success(BillingSubscription(source: "app_store", renews: true, periodEndText: "January 15, 2027")))
        let model = ManageSubscriptionModel(source: billing)
        #expect(!model.paidWithAppStore)

        await model.load()
        #expect(model.paidWithAppStore)
        #expect(model.isVisible)

        // Cancelled in the App Store's settings: read again once back.
        billing.subscription = .success(BillingSubscription(source: "app_store", renews: false, periodEndText: "January 15, 2027"))
        model.openedAppStore()
        await model.refreshAfterManaging()
        #expect(model.subscription == .loaded(BillingSubscription(source: "app_store", renews: false, periodEndText: "January 15, 2027")))
        #expect(billing.reads == 2)
    }

    @Test func aStripeSubscriptionIsNotAnAppStoreOne() async {
        let model = ManageSubscriptionModel(source: FakeBilling(.success(renewing)))
        await model.load()
        #expect(!model.paidWithAppStore)
    }

    @Test func aFailedReadCanBeTriedAgain() async {
        let billing = FakeBilling(.failure(.offline))
        let model = ManageSubscriptionModel(source: billing)

        await model.load()
        #expect(model.subscription == .failed)

        billing.subscription = .success(renewing)
        await model.load()
        #expect(model.subscription == .loaded(renewing))
    }

    @Test func thePaymentsLoadOrSayTheyFailed() async {
        let billing = FakeBilling(.success(renewing))
        let payment = BillingPayment(id: "in_1", amountText: "$5.00", paidAtText: "December 15, 2026")
        billing.paid = .success([payment])
        let model = ManageSubscriptionModel(source: billing)
        #expect(model.payments == .loading)

        await model.loadPayments()
        #expect(model.payments == .loaded([payment]))

        billing.paid = .failure(.offline)
        await model.loadPayments()
        #expect(model.payments == .failed)
    }

    @Test func theSubscriptionIsReadAgainOnlyAfterTheStripePage() async {
        let billing = FakeBilling(.success(renewing))
        let model = ManageSubscriptionModel(source: billing)
        await model.load()
        await model.refreshAfterManaging()
        #expect(billing.reads == 1)

        #expect(await model.portalURL() != nil)
        billing.subscription = .success(cancelled)
        await model.refreshAfterManaging()
        #expect(model.subscription == .loaded(cancelled))
    }

    @Test func aStripePageThatCannotBeMadeSaysSo() async {
        let billing = FakeBilling(.success(renewing))
        billing.portal = .failure(.offline)
        let model = ManageSubscriptionModel(source: billing)

        #expect(await model.portalURL() == nil)
        #expect(model.portalFailed)
        #expect(!model.isOpeningPortal)
    }
}
