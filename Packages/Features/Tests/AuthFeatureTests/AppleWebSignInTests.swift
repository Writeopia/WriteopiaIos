import AuthenticationServices
import Foundation
import Testing
@testable import AuthFeature
import WrAuthCore
import WrSession
import WrStorage

private let loginJson = #"{"accessToken":"a","refreshToken":"r","writeopiaUser":{"id":"u1","email":"ana@example.com","name":"Ana Silva","tier":"FREE"},"enabled":true}"#
private let signUpJson = #"{"signUpToken":"sign-up-token","email":"x7k2@privaterelay.appleid.com","name":"Ana Silva","suggestedUsername":"ana_silva"}"#

private let authorization = AppleWebAuthorization(nonce: AppleSignInNonce(raw: "raw-nonce"), random: "R4nd0m-state_value")

/// The relay's redirect, as Writeopia's `AppleRelayTarget.redirectUrl` writes it (a form encoding).
private func answer(_ query: String) -> URL {
    URL(string: "io.writeopia.auth:/apple?\(query)")!
}

private func makeSession(_ routes: [String: (Int, String)]) -> (AppSession, StubTransport) {
    let transport = StubTransport(routes)
    let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
    let session = AppSession(baseURL: testBaseURL, tokenStore: InMemoryTokenStore(), preferences: Preferences(defaults: defaults), transport: transport)
    session.chooseOnlineSpace()
    return (session, transport)
}

@Suite struct AppleWebAuthorizationTests {
    @Test func thePageIsApplesWithTheAppsServicesIdAndTheRelay() throws {
        let components = try #require(URLComponents(url: authorization.url, resolvingAgainstBaseURL: false))
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })

        #expect(components.host == "appleid.apple.com")
        #expect(components.path == "/auth/authorize")
        #expect(items == [
            "client_id": "io.writeopia.apps",
            "redirect_uri": "https://writeopia.io/api/auth/login/apple/callback",
            "response_type": "code id_token",
            "response_mode": "form_post",
            "scope": "name email",
            "state": "a.R4nd0m-state_value",
            "nonce": AppleSignInNonce(raw: "raw-nonce").hashed,
        ])
    }

    @Test func theStateNamesTheAppLinkAndMatchesTheRelaysPattern() {
        // AppleRelayTarget.STATE: ^(a|d(\d{4,5}))\.[A-Za-z0-9_-]{16,128}$
        let state = AppleWebAuthorization().state
        #expect(state.wholeMatch(of: /a\.[A-Za-z0-9_\-]{16,128}/) != nil)
        #expect(state != AppleWebAuthorization().state)
    }

    @Test func theAnswerGivesTheTokenTheCodeAndTheName() throws {
        let credential = try authorization.credential(
            from: answer("state=a.R4nd0m-state_value&code=c-1&id_token=eyJ.eyJ.sig&name=Ana+Silva")
        )
        #expect(credential == AppleCredential(identityToken: "eyJ.eyJ.sig", authorizationCode: "c-1", name: "Ana Silva"))
    }

    @Test func theNameComesOnlyTheFirstTime() throws {
        let credential = try authorization.credential(from: answer("state=a.R4nd0m-state_value&code=c-1&id_token=t"))
        #expect(credential.name == nil)
    }

    @Test func anAnswerForAnotherSignInIsRefused() {
        #expect(throws: AppleWebSignInError.failed("Apple's answer is for another sign-in")) {
            try authorization.credential(from: answer("state=a.someoneElse0000000&code=c-1&id_token=t"))
        }
    }

    @Test func closingApplesPageIsACancel() {
        #expect(throws: AppleWebSignInError.cancelled) {
            try authorization.credential(from: answer("state=a.R4nd0m-state_value&error=user_cancelled_authorize"))
        }
    }

    @Test func anAnswerWithoutATokenFails() {
        #expect(throws: AppleWebSignInError.failed("Apple's answer has no code or identity token")) {
            try authorization.credential(from: answer("state=a.R4nd0m-state_value&code=c-1"))
        }
    }
}

@Suite struct AppleBrowserLoginTests {
    private func viewModel(_ session: AppSession) -> LoginViewModel {
        LoginViewModel(session: session, dependencies: AuthDependencies(session))
    }

    @Test func anExistingAccountSignsInWithTheRawNonce() async throws {
        let (session, transport) = makeSession([
            "/api/auth/login/apple": (200, loginJson),
            "/api/auth/subscription": (200, freeJson),
        ])
        let viewModel = viewModel(session)
        var opened: (URL, String)?

        await viewModel.signInWithAppleInBrowser(authorization: authorization) { url, scheme in
            opened = (url, scheme)
            return answer("state=a.R4nd0m-state_value&code=c-1&id_token=eyJ.eyJ.sig&name=Ana+Silva")
        }

        #expect(opened?.0 == authorization.url)
        #expect(opened?.1 == "io.writeopia.auth")
        #expect(session.phase == .paywall)
        #expect(viewModel.errorMessage == nil)
        #expect(!viewModel.isAppleLoading)
        let index = try #require(transport.paths.firstIndex(of: "/api/auth/login/apple"))
        let body = try #require(JSONSerialization.jsonObject(with: Data(transport.bodies[index].utf8)) as? [String: String])
        #expect(body == [
            "identityToken": "eyJ.eyJ.sig",
            "authorizationCode": "c-1",
            "nonce": "raw-nonce",
            "name": "Ana Silva",
        ])
    }

    @Test func aNewAccountAsksForAUsername() async {
        let (session, _) = makeSession(["/api/auth/login/apple": (422, signUpJson)])
        let viewModel = viewModel(session)

        await viewModel.signInWithAppleInBrowser(authorization: authorization) { _, _ in
            answer("state=a.R4nd0m-state_value&code=c-1&id_token=t")
        }

        #expect(viewModel.externalSignUp?.username == "ana_silva")
        #expect(viewModel.errorMessage == nil)
    }

    @Test func closingTheBrowserSessionShowsNothing() async {
        let (session, transport) = makeSession([:])
        let viewModel = viewModel(session)

        await viewModel.signInWithAppleInBrowser(authorization: authorization) { _, _ in
            throw ASWebAuthenticationSessionError(.canceledLogin)
        }

        #expect(viewModel.errorMessage == nil)
        #expect(transport.paths.isEmpty)
    }

    @Test func closingApplesPageShowsNothing() async {
        let (session, transport) = makeSession([:])
        let viewModel = viewModel(session)

        await viewModel.signInWithAppleInBrowser(authorization: authorization) { _, _ in
            answer("state=a.R4nd0m-state_value&error=user_cancelled_authorize")
        }

        #expect(viewModel.errorMessage == nil)
        #expect(transport.paths.isEmpty)
    }

    @Test func aBadAnswerSaysAppleSignInFailed() async {
        let (session, transport) = makeSession([:])
        let viewModel = viewModel(session)

        await viewModel.signInWithAppleInBrowser(authorization: authorization) { _, _ in
            answer("state=a.someoneElse0000000&code=c-1&id_token=t")
        }

        #expect(viewModel.errorMessage == AuthError.appleSignInFailed.userMessage)
        #expect(transport.paths.isEmpty)
    }

    @Test func theBrowserIsUsedOnlyWhenTheBuildSaysSo() {
        let (session, _) = makeSession([:])
        #expect(!viewModel(session).signsInWithAppleInBrowser)
    }
}
