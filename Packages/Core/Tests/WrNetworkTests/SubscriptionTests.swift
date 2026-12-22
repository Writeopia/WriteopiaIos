import Foundation
import Testing
import WrBilling
import WrModels
@testable import WrNetwork
import WrStorage

@Suite struct SubscriptionTests {
    private let baseURL = URL(string: "https://example.com")!

    @Test func theStatusIsReadFromTheSubscriptionRoute() async throws {
        let transport = StubTransport([{ _ in
            (200, #"{"premium":false,"tier":"FREE","trialDays":7}"#)
        }])
        let tokens = InMemoryTokenStore(accessToken: "abc")
        let api = BillingAPI(client: APIClient(transport: transport, tokenStore: tokens, baseURL: baseURL))

        let status = try await api.subscription()

        #expect(status == SubscriptionStatus(premium: false, tier: "FREE"))
        #expect(transport.requests[0].url?.path() == "/api/auth/subscription")
        #expect(transport.requests[0].httpMethod == "GET")
        #expect(transport.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer abc")
    }

    @Test func theTierAloneTellsPremium() throws {
        let status = try JSONDecoder().decode(SubscriptionStatus.self, from: Data(#"{"tier":"PREMIUM"}"#.utf8))
        #expect(status.premium)

        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SubscriptionStatus.self, from: Data(#"{"other":"field"}"#.utf8))
        }
    }

    @Test func thePricesAreReadFromTheBillingRouteWithoutASession() async throws {
        let transport = StubTransport([{ _ in
            (200, #"{"defaultCurrency":"USD","suggestedCurrency":"BRL","prices":[{"currency":"BRL","monthlyAmountCents":2490,"formatted":"R$ 24,90"},{"currency":"USD","monthlyAmountCents":500,"formatted":"US$ 5,00"}]}"#)
        }])
        let tokens = InMemoryTokenStore(accessToken: "abc")
        let api = BillingAPI(client: APIClient(transport: transport, tokenStore: tokens, baseURL: baseURL))

        let prices = try await api.billingPrices(languages: ["pt-BR", "en-US"])

        #expect(prices == BillingPrices(defaultCurrency: "USD", suggestedCurrency: "BRL", prices: [
            BillingPrice(currency: "BRL", monthlyAmountCents: 2490, formatted: "R$ 24,90"),
            BillingPrice(currency: "USD", monthlyAmountCents: 500, formatted: "US$ 5,00"),
        ]))
        #expect(prices.suggestedPrice == BillingPrice(currency: "BRL", monthlyAmountCents: 2490, formatted: "R$ 24,90"))
        let url = try #require(transport.requests[0].url)
        #expect(url.path() == "/api/billing/prices")
        let languages = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "languages" }?.value
        #expect(languages == "pt-BR,en-US")
        #expect(transport.requests[0].value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func theSubscriptionThePaymentsAndTheStripePageAreAskedFromBilling() async throws {
        let transport = StubTransport([
            { _ in (200, #"{"source":"stripe","renews":true,"periodEnd":1800000000000,"periodEndText":"January 15, 2027"}"#) },
            { _ in (200, #"{"payments":[{"id":"in_1","amountCents":500,"currency":"USD","amountText":"$5.00","paidAt":1800000000000,"paidAtText":"January 15, 2027"}]}"#) },
            { _ in (200, #"{"url":"https://billing.stripe.com/p/session/1"}"#) },
        ])
        let tokens = InMemoryTokenStore(accessToken: "abc")
        let api = BillingAPI(client: APIClient(transport: transport, tokenStore: tokens, baseURL: baseURL))

        let subscription = try await api.billingSubscription(languages: ["en-US"], timeZone: "UTC")
        let payments = try await api.payments(languages: ["en-US"], timeZone: "UTC")
        let portal = try await api.portalURL()

        #expect(subscription == BillingSubscription(source: "stripe", renews: true, periodEndText: "January 15, 2027"))
        #expect(payments == [BillingPayment(id: "in_1", amountText: "$5.00", paidAtText: "January 15, 2027")])
        #expect(portal.absoluteString == "https://billing.stripe.com/p/session/1")
        #expect(transport.requests.map { $0.url?.path() } == ["/api/billing/subscription", "/api/billing/payments", "/api/billing/portal"])
        #expect(transport.requests[1].url?.query() == "languages=en-US&timeZone=UTC")
        #expect(transport.requests[2].httpBody.map { String(decoding: $0, as: UTF8.self) } == #"{"returnTo":"app"}"#)
    }

    @Test func thePriceShownIsTheOneInTheSuggestedCurrency() {
        let prices = BillingPrices(defaultCurrency: "USD", suggestedCurrency: "EUR", prices: [
            BillingPrice(currency: "EUR", monthlyAmountCents: 500, formatted: "5,00 €"),
            BillingPrice(currency: "USD", monthlyAmountCents: 500, formatted: "$5.00"),
        ])

        #expect(prices.suggestedPrice?.currency == "EUR")
        let missing = BillingPrices(defaultCurrency: "USD", suggestedCurrency: "BRL", prices: [BillingPrice(currency: "USD", monthlyAmountCents: 500, formatted: "$5.00")])
        #expect(missing.suggestedPrice == nil)
    }
}
