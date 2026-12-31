import Foundation
import Testing
import WrBilling
import WrNetwork
import WrStorage

/// `BillingAPI.checkoutURL`, the Stripe Checkout of the Mac build sold outside the App Store: the
/// request and the answers of `POST /api/billing/checkout` (features/macdirect.md).
@Suite struct StripeCheckoutTests {
    private func api(_ handlers: [StubTransport.Handler]) -> (BillingAPI, StubTransport) {
        let transport = StubTransport(handlers)
        let client = APIClient(transport: transport, tokenStore: InMemoryTokenStore(accessToken: "abc"), baseURL: URL(string: "https://example.com")!)
        return (BillingAPI(client: client), transport)
    }

    @Test func asksForAPageThatReturnsToTheApp() async throws {
        let (api, transport) = api([{ _ in (200, #"{"url":"https://checkout.stripe.com/c/pay/cs_1"}"#) }])

        let url = try await api.checkoutURL(currency: "BRL")

        #expect(url == URL(string: "https://checkout.stripe.com/c/pay/cs_1"))
        let request = try #require(transport.requests.first)
        #expect(request.url?.path() == "/api/billing/checkout")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer abc")
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String]
        #expect(body == ["currency": "BRL", "returnTo": "app"])
    }

    @Test func withoutACurrencyTheServerPicksIt() async throws {
        let (api, transport) = api([{ _ in (200, #"{"url":"https://checkout.stripe.com/c/pay/cs_1"}"#) }])

        _ = try await api.checkoutURL(currency: nil)

        let body = try JSONSerialization.jsonObject(with: transport.requests.first?.httpBody ?? Data()) as? [String: Any]
        #expect(body?["returnTo"] as? String == "app")
        #expect(body?["currency"] == nil || body?["currency"] is NSNull)
    }

    @Test func alreadyPremiumIsSaid() async {
        let (api, _) = api([{ _ in (409, "The account is already premium") }])

        await #expect(throws: StripeCheckoutError.alreadyPremium) { try await api.checkoutURL(currency: nil) }
    }

    @Test func aLockedCurrencyIsReadFromTheBody() async {
        let (api, _) = api([{ _ in (422, #"{"currency":"EUR"}"#) }])

        await #expect(throws: StripeCheckoutError.currencyLocked("EUR")) { try await api.checkoutURL(currency: "BRL") }
    }

    @Test func anythingElseIsUnavailable() async {
        for status in [400, 404, 500, 503] {
            let (api, _) = api([{ _ in (status, "no") }])
            await #expect(throws: StripeCheckoutError.unavailable) { try await api.checkoutURL(currency: nil) }
        }
    }
}
