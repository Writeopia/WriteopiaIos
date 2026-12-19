import Foundation
import Testing
@testable import WrNetwork
import WrStorage

@Suite struct APIConfigTests {
    @Test func noOverrideIsTheDefaultBackend() {
        #expect(APIConfig.baseURL(override: nil) == URL(string: "https://writeopia.io")!)
        #expect(APIConfig.baseURL(override: "  ") == URL(string: "https://writeopia.io")!)
        #expect(APIConfig.baseURL(override: "not a url") == URL(string: "https://writeopia.io")!)
    }

    @Test func anOverrideEndingInApiLosesIt() {
        #expect(APIConfig.baseURL(override: "https://writeopia.io/api") == URL(string: "https://writeopia.io")!)
        #expect(APIConfig.baseURL(override: "https://writeopia.io/api/") == URL(string: "https://writeopia.io")!)
        #expect(APIConfig.baseURL(override: "http://localhost:8080/API") == URL(string: "http://localhost:8080")!)
    }

    @Test func anOverrideWithoutApiIsKept() {
        #expect(APIConfig.baseURL(override: "http://localhost:8080") == URL(string: "http://localhost:8080")!)
        #expect(APIConfig.baseURL(override: "http://localhost:8080/") == URL(string: "http://localhost:8080")!)
        #expect(APIConfig.baseURL(override: "https://example.com/gateway") == URL(string: "https://example.com/gateway")!)
        #expect(APIConfig.baseURL(override: "https://example.com/rapid") == URL(string: "https://example.com/rapid")!)
    }

    /// The case that broke the sign-in: the login request went to /api/api/auth/login.
    @Test func requestsGoToASingleApi() async throws {
        let transport = StubTransport([{ _ in (200, "{}") }])
        let client = APIClient(
            transport: transport,
            tokenStore: InMemoryTokenStore(),
            baseURL: APIConfig.baseURL(override: "https://writeopia.io/api")
        )
        try await client.perform(.post, "api/auth/login", body: EmptyBody(), authenticated: false)
        #expect(transport.requests.map { $0.url!.path() } == ["/api/auth/login"])
    }
}
