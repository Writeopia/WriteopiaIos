import AuthenticationServices
import Foundation
import Testing
@testable import AuthFeature
import WrAuthCore
import WrSession
import WrStorage

private let appleLoginJson = #"{"accessToken":"a","refreshToken":"r","writeopiaUser":{"id":"u1","email":"ana@example.com","name":"Ana Silva","tier":"FREE"},"enabled":true}"#
private let appleSignUpJson = #"{"signUpToken":"sign-up-token","email":"x7k2@privaterelay.appleid.com","name":"Ana Silva","suggestedUsername":"ana_silva"}"#
private let legalJson = #"{"type":"terms","version":"v1","effectiveDate":"2026-11-12","title":"Terms of Service","sections":[]}"#

private let credential = AppleCredential(identityToken: "identity-token", authorizationCode: "code-1", name: "Ana Silva")
private let nonce = AppleSignInNonce(raw: "raw-nonce")

private func makeSession(_ routes: [String: (Int, String)]) -> (AppSession, StubTransport) {
    let transport = StubTransport(routes)
    let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
    let session = AppSession(baseURL: testBaseURL, tokenStore: InMemoryTokenStore(), preferences: Preferences(defaults: defaults), transport: transport)
    session.chooseOnlineSpace()
    return (session, transport)
}

private func json(_ body: String) throws -> [String: String] {
    try #require(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: String])
}

@Suite struct AppleSignInNonceTests {
    @Test func hashIsTheLowercaseHexSha256OfTheRawNonce() {
        // SHA-256("abc"), FIPS 180-2 appendix B.1.
        #expect(AppleSignInNonce(raw: "abc").hashed == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func randomNoncesAreUrlSafeAndDifferent() {
        let raw = AppleSignInNonce().raw
        #expect(raw.count == 43)
        #expect(raw.wholeMatch(of: /[A-Za-z0-9\-_]+/) != nil)
        #expect(raw != AppleSignInNonce().raw)
    }

    @Test func theNameIsFormattedAndAnEmptyOneIsNone() {
        var components = PersonNameComponents()
        components.givenName = "Ana"
        components.familyName = "Silva"
        #expect(AppleCredential.displayName(components)?.contains("Ana") == true)
        #expect(AppleCredential.displayName(components)?.contains("Silva") == true)
        #expect(AppleCredential.displayName(PersonNameComponents()) == nil)
        #expect(AppleCredential.displayName(nil) == nil)
    }
}

@Suite struct AppleLoginTests {
    private func viewModel(_ session: AppSession) -> LoginViewModel {
        let viewModel = LoginViewModel(session: session, dependencies: AuthDependencies(session))
        viewModel.prepareAppleRequest(ASAuthorizationAppleIDProvider().createRequest(), nonce: nonce)
        return viewModel
    }

    @Test func theRequestAsksForTheNameAndEmailWithTheHashedNonce() {
        let (session, _) = makeSession([:])
        let request = ASAuthorizationAppleIDProvider().createRequest()

        LoginViewModel(session: session, dependencies: AuthDependencies(session)).prepareAppleRequest(request, nonce: nonce)

        #expect(request.requestedScopes == [.fullName, .email])
        #expect(request.nonce == nonce.hashed)
    }

    @Test func anExistingAccountSignsInAndGoesToThePaywall() async throws {
        let (session, transport) = makeSession([
            "/api/auth/login/apple": (200, appleLoginJson),
            "/api/auth/subscription": (200, freeJson),
        ])
        let viewModel = viewModel(session)

        await viewModel.signInWithApple(credential)

        #expect(session.phase == .paywall)
        #expect(session.user?.email == "ana@example.com")
        #expect(viewModel.errorMessage == nil)
        let body = try json(transport.bodies[transport.paths.firstIndex(of: "/api/auth/login/apple")!])
        #expect(body == [
            "identityToken": "identity-token",
            "authorizationCode": "code-1",
            "nonce": "raw-nonce",
            "name": "Ana Silva",
        ])
    }

    @Test func aNewAccountAsksForAUsername() async {
        let (session, _) = makeSession(["/api/auth/login/apple": (422, appleSignUpJson)])
        let viewModel = viewModel(session)

        await viewModel.signInWithApple(credential)

        #expect(viewModel.externalSignUp?.username == "ana_silva")
        #expect(viewModel.externalSignUp?.signUp.email == "x7k2@privaterelay.appleid.com")
        #expect(viewModel.externalSignUp?.signUp.token == "sign-up-token")
        #expect(viewModel.errorMessage == nil)
        #expect(session.phase != .paywall)
    }

    @Test func aNonceIsUsedOnce() async {
        let (session, transport) = makeSession(["/api/auth/login/apple": (401, "Invalid Apple sign-in")])
        let viewModel = viewModel(session)

        await viewModel.signInWithApple(credential)
        await viewModel.signInWithApple(credential)

        #expect(transport.paths == ["/api/auth/login/apple"])
        #expect(viewModel.errorMessage == AuthError.appleSignInFailed.userMessage)
    }

    @Test func closingApplesSheetShowsNothing() async {
        let (session, transport) = makeSession([:])
        let viewModel = viewModel(session)

        await viewModel.completeApple(.failure(ASAuthorizationError(.canceled)))

        #expect(viewModel.errorMessage == nil)
        #expect(transport.paths.isEmpty)
    }

    @Test func anotherFailureOfApplesSheetSaysSo() async {
        let (session, _) = makeSession([:])
        let viewModel = viewModel(session)

        await viewModel.completeApple(.failure(ASAuthorizationError(.failed)))

        #expect(viewModel.errorMessage == AuthError.appleSignInFailed.userMessage)
    }

    @Test func anAccountBeingDeletedSaysSo() async {
        let (session, _) = makeSession(["/api/auth/login/apple": (403, "Account is being deleted")])
        let viewModel = viewModel(session)

        await viewModel.signInWithApple(credential)

        #expect(viewModel.errorMessage == AuthError.accountDeletionPending.userMessage)
    }

    @Test func aRefusedSignInFails() async {
        let (session, _) = makeSession(["/api/auth/login/apple": (401, "Invalid Apple sign-in")])
        let viewModel = viewModel(session)

        await viewModel.signInWithApple(credential)

        #expect(viewModel.errorMessage == AuthError.appleSignInFailed.userMessage)
        #expect(session.user == nil)
    }
}

@Suite struct AppleSignUpTests {
    private let signUp = AppleSignUp(signUpToken: "sign-up-token", email: "x7k2@privaterelay.appleid.com", name: "", suggestedUsername: "ana")

    @Test func createsTheAccountWithTheSignUpTokenUsernameAndTerms() async throws {
        let (session, transport) = makeSession([
            "/api/auth/legal/terms": (200, legalJson),
            "/api/auth/login/apple": (200, appleLoginJson),
            "/api/auth/subscription": (200, premiumJson),
        ])
        let viewModel = ExternalSignUpViewModel(signUp: .apple(signUp), session: session, dependencies: AuthDependencies(session))

        viewModel.username = " ana_b "
        viewModel.termsAccepted = true
        #expect(await viewModel.create())

        #expect(session.phase == .chooseWorkspace)
        let body = try json(transport.bodies[transport.paths.firstIndex(of: "/api/auth/login/apple")!])
        #expect(body == ["signUpToken": "sign-up-token", "username": "ana_b", "acceptedLegalVersion": "v1"])
    }

    @Test func aTakenUsernameIsShownUntilChanged() async {
        let (session, _) = makeSession([
            "/api/auth/legal/terms": (200, legalJson),
            "/api/auth/login/apple": (409, "Username taken"),
        ])
        let viewModel = ExternalSignUpViewModel(signUp: .apple(signUp), session: session, dependencies: AuthDependencies(session))
        viewModel.termsAccepted = true

        #expect(await viewModel.create() == false)
        #expect(viewModel.usernameHint == "This username is already taken.")

        viewModel.username = "ana2"
        viewModel.usernameChanged()
        #expect(viewModel.canCreate)
    }

    @Test func anExpiredSignUpSaysAppleFailed() async {
        let (session, _) = makeSession([
            "/api/auth/legal/terms": (200, legalJson),
            "/api/auth/login/apple": (401, "Invalid Apple sign-in"),
        ])
        let viewModel = ExternalSignUpViewModel(signUp: .apple(signUp), session: session, dependencies: AuthDependencies(session))
        viewModel.termsAccepted = true

        #expect(await viewModel.create() == false)
        #expect(viewModel.errorMessage == AuthError.appleSignInFailed.userMessage)
    }
}
