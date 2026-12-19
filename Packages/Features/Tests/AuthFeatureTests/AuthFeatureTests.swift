import Foundation
import Testing
@testable import AuthFeature
import WrAuthCore
import WrModels
import WrNetwork
import WrSession
import WrStorage
import WorkspaceAssistantFeature

final class StubTransport: HTTPTransport {
    private(set) var paths: [String] = []
    private(set) var urls: [URL] = []
    private(set) var bodies: [String] = []
    /// Can be changed between calls, e.g. once the user subscribed.
    var routes: [String: (Int, String)]

    init(_ routes: [String: (Int, String)]) {
        self.routes = routes
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let path = request.url!.path()
        paths.append(path)
        urls.append(request.url!)
        bodies.append(String(decoding: request.httpBody ?? Data(), as: UTF8.self))
        let (status, body) = routes[path] ?? (404, "")
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

/// The tests drive the flow with a real session, as the app does (it declares the same).
extension AppSession: AuthSession {}

extension AuthDependencies {
    /// The backend services of `session`, as the app passes them.
    init(_ session: AppSession) {
        self.init(
            authAPI: session.authAPI,
            billingAPI: session.billingAPI,
            workspacesAPI: session.workspacesAPI,
            workspaceInterviewAPI: WorkspaceInterviewService(client: session.client),
            workspaceInterviews: InMemoryWorkspaceInterviewStore()
        )
    }
}

/// The backend of the tests, fixed so a `WRITEOPIA_BASE_URL` set in the shell doesn't change the paths.
let testBaseURL = URL(string: "https://writeopia.io")!

private let legalJson = #"{"type":"terms","version":"v1","effectiveDate":"2026-11-12","title":"Terms of Service","sections":[{"heading":"1. Agreement","body":"Hello"}]}"#

private let userJson = #"{"id":"u1","email":"ana@writeopia.io","name":"Ana"}"#

let premiumJson = #"{"premium":true,"tier":"PREMIUM"}"#
let freeJson = #"{"premium":false,"tier":"FREE"}"#
let pricesJson = #"{"defaultCurrency":"USD","suggestedCurrency":"USD","prices":[{"currency":"BRL","monthlyAmountCents":2490,"formatted":"R$ 24,90"},{"currency":"EUR","monthlyAmountCents":500,"formatted":"€5.00"},{"currency":"USD","monthlyAmountCents":500,"formatted":"$5.00"}]}"#
let premiumUser = User(id: "u1", email: "ana@writeopia.io", name: "Ana", tier: "PREMIUM")

private func makeSession(
    _ routes: [String: (Int, String)] = [:],
    tokens: InMemoryTokenStore = InMemoryTokenStore()
) -> (AppSession, StubTransport) {
    let transport = StubTransport(routes)
    let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
    let session = AppSession(baseURL: testBaseURL, tokenStore: tokens, preferences: Preferences(defaults: defaults), transport: transport)
    return (session, transport)
}

@Suite struct PasswordValidatorTests {
    @Test func strengthFollowsComposeRules() {
        #expect(PasswordValidator.validate("").strength == .none)
        #expect(PasswordValidator.validate("abc").strength == .weak)
        #expect(PasswordValidator.validate("abcdefgh").strength == .medium)
        #expect(PasswordValidator.validate("ab!").strength == .medium)
        #expect(PasswordValidator.validate("abcdefg!").strength == .strong)
        #expect(PasswordValidator.validate("abcdefg!").isValid)
    }

    @Test func fieldRulesMatchBackend() {
        #expect(FieldValidator.isValidEmail("a@b.io"))
        #expect(!FieldValidator.isValidEmail("a@b"))
        #expect(FieldValidator.isValidUsername("ana_b-1"))
        #expect(!FieldValidator.isValidUsername("an"))
        #expect(!FieldValidator.isValidUsername("ana b"))
        #expect(!FieldValidator.isValidWorkspaceName("ab"))
    }
}

@Suite struct AuthFlowTests {
    @Test func startsOnSpaceChoiceAndOfflineGoesStraightToApp() {
        let (session, _) = makeSession()
        #expect(session.phase == .spaceChoice)

        session.chooseOfflineSpace()

        #expect(session.phase == .ready)
        #expect(session.workspace == .local)
        #expect(!session.isOnline)
    }

    @Test func offlineSetupStepsRunBeforeTheApp() {
        let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let session = AppSession(
            baseURL: testBaseURL,
            tokenStore: InMemoryTokenStore(),
            preferences: Preferences(defaults: defaults),
            transport: StubTransport([:]),
            offlineSetupSteps: [.localAi, .localFolder]
        )

        session.chooseOfflineSpace()
        #expect(session.phase == .offlineSetup(.localAi))
        // Saved before the setup, so quitting in the middle lands in the app next time.
        #expect(session.spaceType == .offline)
        #expect(session.workspace == .local)

        session.advanceOfflineSetup()
        #expect(session.phase == .offlineSetup(.localFolder))

        session.advanceOfflineSetup()
        #expect(session.phase == .ready)

        // Outside the setup it does nothing.
        session.advanceOfflineSetup()
        #expect(session.phase == .ready)
    }

    @Test func offlineSetupCanGoBackToTheSpaceChoice() {
        let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let session = AppSession(
            baseURL: testBaseURL,
            tokenStore: InMemoryTokenStore(),
            preferences: Preferences(defaults: defaults),
            transport: StubTransport([:]),
            offlineSetupSteps: [.localAi, .localFolder]
        )

        session.chooseOfflineSpace()
        session.advanceOfflineSetup()
        #expect(session.phase == .offlineSetup(.localFolder))

        session.retreatOfflineSetup()
        #expect(session.phase == .offlineSetup(.localAi))

        session.retreatOfflineSetup()
        #expect(session.phase == .spaceChoice)
        #expect(session.spaceType == nil)
    }

    @Test func loginStoresTokensAndAsksForWorkspace() async {
        let tokens = InMemoryTokenStore()
        let (session, transport) = makeSession(
            [
                "/api/auth/login": (200, #"{"accessToken":"a","refreshToken":"r","writeopiaUser":\#(userJson),"enabled":true}"#),
                "/api/auth/subscription": (200, premiumJson),
            ],
            tokens: tokens
        )
        session.chooseOnlineSpace()
        #expect(session.phase == .signedOut)

        let viewModel = LoginViewModel(session: session, dependencies: AuthDependencies(session))
        viewModel.email = "ana@writeopia.io"
        viewModel.password = "secret"
        await viewModel.logIn()

        #expect(viewModel.errorMessage == nil)
        #expect(transport.paths == ["/api/auth/login", "/api/auth/subscription"])
        #expect(tokens.accessToken == "a")
        #expect(session.user?.name == "Ana")
        #expect(session.user?.isPremium == true)
        #expect(session.phase == .chooseWorkspace)

        // The workspace is brought to the device before the documents, like the Compose app.
        session.select(workspace: Workspace(id: "w1", userId: "u1", name: "Team", role: "ADMIN"))
        #expect(session.phase == .syncingWorkspace)
        #expect(session.isOnline)

        session.workspaceSynced()
        #expect(session.phase == .ready)
    }

    @Test func theNextLaunchGoesStraightToTheDocuments() {
        let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let tokens = InMemoryTokenStore(accessToken: "a", refreshToken: "r")
        let first = AppSession(baseURL: testBaseURL, tokenStore: tokens, preferences: Preferences(defaults: defaults), transport: StubTransport([:]))
        first.updateUser(premiumUser)
        first.chooseOnlineSpace()
        first.select(workspace: Workspace(id: "w1", userId: "u1", name: "Team", role: "ADMIN"))
        #expect(first.phase == .syncingWorkspace)

        let transport = StubTransport([:])
        let next = AppSession(baseURL: testBaseURL, tokenStore: tokens, preferences: Preferences(defaults: defaults), transport: transport)
        #expect(next.phase == .ready)
        // Premium users open offline: the backend isn't asked.
        #expect(transport.paths.isEmpty)
    }

    @Test func workspaceSyncedOnlyLeavesTheSyncScreen() {
        let (session, _) = makeSession()
        session.chooseOnlineSpace()
        #expect(session.phase == .signedOut)

        session.workspaceSynced()
        #expect(session.phase == .signedOut)
    }

    @Test func invalidCredentialsShowError() async {
        let (session, _) = makeSession(["/api/auth/login": (401, "Invalid credentials")])
        session.chooseOnlineSpace()

        let viewModel = LoginViewModel(session: session, dependencies: AuthDependencies(session))
        viewModel.email = "ana@writeopia.io"
        viewModel.password = "wrong"
        await viewModel.logIn()

        #expect(viewModel.errorMessage == "Wrong email or password.")
        #expect(session.phase == .signedOut)
    }

    @Test func unconfirmedEmailGoesToConfirmationThenToWorkspaces() async {
        let (session, transport) = makeSession([
            "/api/auth/login": (200, #"{"accessToken":null,"refreshToken":null,"writeopiaUser":\#(userJson),"enabled":false}"#),
            "/api/auth/email/resend": (200, #"{"success":true,"message":"Confirmation email sent"}"#),
            "/api/auth/email/confirm": (200, #"{"accessToken":"a","refreshToken":"r","writeopiaUser":\#(userJson),"enabled":true}"#),
            "/api/auth/subscription": (200, premiumJson),
        ])
        session.chooseOnlineSpace()

        let login = LoginViewModel(session: session, dependencies: AuthDependencies(session))
        login.email = "ana@writeopia.io"
        login.password = "secret"
        await login.logIn()

        #expect(session.phase == .emailConfirmation(email: "ana@writeopia.io"))
        #expect(transport.paths.contains("/api/auth/email/resend"))

        let confirmation = EmailConfirmationViewModel(email: "ana@writeopia.io", session: session, dependencies: AuthDependencies(session))
        confirmation.code = "123456"
        await confirmation.confirm()

        #expect(session.phase == .chooseWorkspace)
    }

    @Test func registerVerifiesEmailBeforeCreatingTheAccount() async {
        let ok = #"{"success":true,"message":"ok"}"#
        let tokens = InMemoryTokenStore()
        let (session, transport) = makeSession([
            "/api/auth/register/email/send": (200, ok),
            "/api/auth/register/email/verify": (200, ok),
            "/api/auth/legal/terms": (200, legalJson),
            "/api/auth/register": (201, #"{"writeopiaUser":\#(userJson),"emailConfirmationRequired":false,"accessToken":"a","refreshToken":"r"}"#),
            "/api/auth/subscription": (200, premiumJson),
        ], tokens: tokens)
        session.chooseOnlineSpace()

        let viewModel = RegisterViewModel(session: session, dependencies: AuthDependencies(session))
        viewModel.email = " Ana@Writeopia.io "
        #expect(await viewModel.sendCode())
        #expect(viewModel.resendCooldown > 0)

        viewModel.code = "123456"
        #expect(await viewModel.verifyCode())
        #expect(transport.paths == ["/api/auth/register/email/send", "/api/auth/register/email/verify"])

        viewModel.name = "Ana"
        viewModel.username = "ana"
        viewModel.workspaceName = "Ana's team"
        viewModel.password = "abcdefg!"
        viewModel.termsAccepted = true
        #expect(viewModel.canRegister)

        await viewModel.register()

        #expect(transport.paths.suffix(3) == ["/api/auth/legal/terms", "/api/auth/register", "/api/auth/subscription"])
        #expect(transport.bodies.dropLast().last?.contains(#""acceptedLegalVersion":"v1""#) == true)
        #expect(tokens.accessToken == "a")
        #expect(session.phase == .chooseWorkspace)
    }

    @Test func registeringNeedsTheTermsToBeAccepted() async {
        let (session, _) = makeSession([
            "/api/auth/username/available": (200, #"{"available":true}"#),
        ])

        let viewModel = RegisterViewModel(session: session, dependencies: AuthDependencies(session))
        viewModel.name = "Ana"
        viewModel.username = "ana"
        viewModel.workspaceName = "Ana's team"
        viewModel.password = "abcdefg!"
        await viewModel.checkUsernameAvailability()
        #expect(!viewModel.canRegister)

        viewModel.termsAccepted = true
        #expect(viewModel.canRegister)

        viewModel.termsAccepted = false
        #expect(!viewModel.canRegister)
    }

    @Test func takenUsernameIsFlaggedAndBlocksRegistering() async {
        let (session, transport) = makeSession([
            "/api/auth/username/available": (200, #"{"available":false}"#),
        ])

        let viewModel = RegisterViewModel(session: session, dependencies: AuthDependencies(session))
        viewModel.name = "Ana"
        viewModel.username = "ana"
        viewModel.workspaceName = "Ana's team"
        viewModel.password = "abcdefg!"
        viewModel.termsAccepted = true

        await viewModel.checkUsernameAvailability()

        #expect(transport.paths == ["/api/auth/username/available"])
        #expect(viewModel.usernameAvailability == .taken)
        #expect(viewModel.usernameHint == "This username is already taken.")
        #expect(!viewModel.canRegister)
    }

    @Test func freeUsernameCanBeRegistered() async {
        let (session, _) = makeSession([
            "/api/auth/username/available": (200, #"{"available":true}"#),
        ])

        let viewModel = RegisterViewModel(session: session, dependencies: AuthDependencies(session))
        viewModel.name = "Ana"
        viewModel.username = "ana"
        viewModel.workspaceName = "Ana's team"
        viewModel.password = "abcdefg!"
        viewModel.termsAccepted = true

        await viewModel.checkUsernameAvailability()

        #expect(viewModel.usernameAvailability == .available)
        #expect(viewModel.canRegister)
    }

    @Test func invalidUsernameIsNotChecked() async {
        let (session, transport) = makeSession()
        let viewModel = RegisterViewModel(session: session, dependencies: AuthDependencies(session))
        viewModel.username = "ab"

        await viewModel.checkUsernameAvailability()

        #expect(transport.paths.isEmpty)
        #expect(viewModel.usernameAvailability == .unknown)
    }

    @Test func wrongRegisterCodeShowsErrorAndCreatesNothing() async {
        let (session, transport) = makeSession([
            "/api/auth/register/email/verify": (400, #"{"success":false,"message":"Invalid or expired verification code"}"#),
        ])
        session.chooseOnlineSpace()

        let viewModel = RegisterViewModel(session: session, dependencies: AuthDependencies(session))
        viewModel.email = "ana@writeopia.io"
        viewModel.code = "000000"

        #expect(await viewModel.verifyCode() == false)
        #expect(viewModel.errorMessage == AuthError.invalidCode.userMessage)
        #expect(!transport.paths.contains("/api/auth/register"))
    }

    @Test func invalidEmailCannotAskForRegisterCode() async {
        let (session, transport) = makeSession()
        let viewModel = RegisterViewModel(session: session, dependencies: AuthDependencies(session))
        viewModel.email = "ana@writeopia"

        #expect(!viewModel.canSendCode)
        #expect(await viewModel.sendCode() == false)
        #expect(transport.paths.isEmpty)
    }

    @Test func passwordRecoveryRunsAllSteps() async {
        let ok = #"{"success":true,"message":"ok"}"#
        let (session, transport) = makeSession([
            "/api/auth/password/forgot": (200, ok),
            "/api/auth/password/verify-code": (200, ok),
            "/api/auth/password/reset-with-code": (200, ok),
        ])

        let viewModel = ForgotPasswordViewModel(authAPI: session.authAPI)
        viewModel.email = "Ana@Writeopia.io"
        #expect(await viewModel.sendCode())
        #expect(viewModel.resendCooldown > 0)

        viewModel.code = "123456"
        #expect(await viewModel.verifyCode())

        viewModel.password = "abcdefg!"
        viewModel.repeatPassword = "abcdefg!"
        #expect(await viewModel.resetPassword())
        #expect(viewModel.didResetPassword)
        #expect(transport.paths == ["/api/auth/password/forgot", "/api/auth/password/verify-code", "/api/auth/password/reset-with-code"])
    }

    @Test func invalidResetCodeShowsError() async {
        let (session, _) = makeSession([
            "/api/auth/password/verify-code": (400, #"{"success":false,"message":"Invalid or expired code"}"#),
        ])
        let viewModel = ForgotPasswordViewModel(authAPI: session.authAPI)
        viewModel.email = "ana@writeopia.io"
        viewModel.code = "0000"

        #expect(await viewModel.verifyCode() == false)
        #expect(viewModel.errorMessage == AuthError.invalidCode.userMessage)
    }

    @Test func workspacesLoadAndCanBeCreated() async {
        let (session, transport) = makeSession(
            [
                "/api/workspace/user": (200, #"[{"id":"w2","userId":"u1","name":"Zeta","role":"USER","documentCount":1},{"id":"w1","userId":"u1","name":"Alpha","role":"ADMIN","documentCount":4}]"#),
                "/api/workspace/create": (201, #"{"message":"Workspace created"}"#),
                "/api/auth/user/current": (200, userJson),
            ],
            tokens: InMemoryTokenStore(accessToken: "a", refreshToken: "r")
        )

        let viewModel = ChooseWorkspaceViewModel(session: session, dependencies: AuthDependencies(session))
        await viewModel.load()
        #expect(viewModel.workspaces.map(\.name) == ["Alpha", "Zeta"])
        #expect(session.user?.name == "Ana")

        #expect(await viewModel.create(name: "x") == false)
        #expect(await viewModel.create(name: "New team"))
        #expect(transport.paths.contains("/api/workspace/create"))

        viewModel.select(viewModel.workspaces[0])
        #expect(session.workspace?.id == "w1")
    }

    @Test func switchingSpaceAndSigningInFromOffline() async {
        let tokens = InMemoryTokenStore(accessToken: "a", refreshToken: "r")
        let (session, _) = makeSession(
            [
                "/api/auth/logout": (200, "Logged out successfully"),
                "/api/auth/subscription": (200, premiumJson),
            ],
            tokens: tokens
        )
        session.updateUser(premiumUser)
        session.chooseOfflineSpace()

        // No workspace yet: the paywall asks the backend, the stored tier isn't trusted.
        session.signIn()
        #expect(session.phase == .paywall)
        await PaywallViewModel(session: session, dependencies: AuthDependencies(session)).start()
        #expect(session.phase == .chooseWorkspace)

        session.select(workspace: Workspace(id: "w1", userId: "u1", name: "Team", role: "ADMIN"))
        session.switchSpace()
        #expect(session.phase == .spaceChoice)

        session.chooseOnlineSpace()
        #expect(session.phase == .ready)

        await session.logout()
        #expect(tokens.accessToken == nil)
        #expect(session.phase == .spaceChoice)
        #expect(session.spaceType == nil)
    }
}

@Suite struct DeleteWorkspaceTests {
    private let team = Workspace(id: "w1", userId: "u1", name: "Team", role: "ADMIN")

    private func session(_ routes: [String: (Int, String)]) -> (AppSession, StubTransport) {
        let (session, transport) = makeSession(routes, tokens: InMemoryTokenStore(accessToken: "a", refreshToken: "r"))
        session.updateUser(premiumUser)
        session.chooseOnlineSpace()
        session.select(workspace: team)
        session.workspaceSynced()
        return (session, transport)
    }

    @Test func deletingTheWorkspaceGoesBackToThePicker() async throws {
        let (session, transport) = session(["/api/docs/workspace/w1": (204, "")])

        try await session.deleteWorkspace()

        #expect(transport.paths == ["/api/docs/workspace/w1"])
        #expect(session.workspace == nil)
        #expect(session.onlineWorkspaceId == nil)
        #expect(session.phase == .chooseWorkspace)
        #expect(session.isOnline)
    }

    /// The answer of a deletion that went through was lost: asking again answers 403, but the
    /// workspace isn't listed anymore, so it is gone.
    @Test func aWorkspaceNoLongerListedCountsAsDeleted() async throws {
        let (session, _) = session([
            "/api/docs/workspace/w1": (403, "Only an admin of the workspace can delete it."),
            "/api/workspace/user": (200, "[]"),
        ])

        try await session.deleteWorkspace()

        #expect(session.workspace == nil)
        #expect(session.phase == .chooseWorkspace)
    }

    @Test func onlyAnAdminCanDeleteTheWorkspace() async {
        let (session, _) = session([
            "/api/docs/workspace/w1": (403, ""),
            "/api/workspace/user": (200, #"[{"id":"w1","userId":"u1","name":"Team","role":"USER"}]"#),
        ])

        await #expect(throws: APIError.forbidden("Only an admin of the workspace can delete it.")) {
            try await session.deleteWorkspace()
        }
        #expect(session.workspace == team)
        #expect(session.phase == .ready)
    }
}

@Suite struct AiProviderTests {
    private func session(online: Bool, appleIntelligence: Bool, defaults: UserDefaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!) -> AppSession {
        let session = AppSession(
            baseURL: testBaseURL,
            tokenStore: InMemoryTokenStore(accessToken: online ? "token" : nil),
            preferences: Preferences(defaults: defaults),
            transport: StubTransport([:]),
            isAppleIntelligenceAvailable: { appleIntelligence }
        )
        if online {
            session.chooseOnlineSpace()
            session.select(workspace: Workspace(id: "w1", userId: "u1", name: "Team", role: "ADMIN"))
            session.workspaceSynced()
        } else {
            session.chooseOfflineSpace()
        }
        return session
    }

    @Test func cloudNeedsAWorkspaceOfTheOpenSpace() {
        let session = AppSession(
            baseURL: testBaseURL,
            tokenStore: InMemoryTokenStore(accessToken: "token"),
            preferences: Preferences(defaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!),
            transport: StubTransport([:]),
            isAppleIntelligenceAvailable: { false }
        )
        session.chooseOnlineSpace()
        session.aiProvider = .cloud
        #expect(session.aiClient == nil)
    }

    @Test func cloudServicesNeedAnOnlineWorkspaceWhateverTheAi() {
        // The app builds the services of the cloud (presentations among them) for the online
        // workspace, so an online workspace has them with any AI picked.
        let cloud = session(online: true, appleIntelligence: true)
        cloud.aiProvider = .cloud
        #expect(cloud.onlineWorkspaceId != nil)

        let ollama = session(online: true, appleIntelligence: true)
        ollama.aiProvider = .ollama
        ollama.localAiModel = "gemma"
        #expect(ollama.onlineWorkspaceId != nil)

        // Not in the private space, where nothing is published.
        let offline = session(online: false, appleIntelligence: true)
        #expect(offline.onlineWorkspaceId == nil)
    }

    @Test func appleIntelligenceIsTheDefaultInBothSpaces() {
        let offline = session(online: false, appleIntelligence: true)
        #expect(offline.aiProvider == .appleIntelligence)
        #expect(offline.aiClient === offline.appleIntelligence)

        let online = session(online: true, appleIntelligence: true)
        #expect(online.aiClient === online.appleIntelligence)
    }

    @Test func cloudIsUsedWhenAppleIntelligenceIsUnavailable() {
        let online = session(online: true, appleIntelligence: false)
        #expect(online.aiClient === online.aiAPI)

        // The private space has no backend: no AI at all.
        #expect(session(online: false, appleIntelligence: false).aiClient == nil)
    }

    @Test func cloudCanBePickedInTheOpenSpaceAndIsRemembered() {
        let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let online = session(online: true, appleIntelligence: true, defaults: defaults)

        online.aiProvider = .cloud

        #expect(online.aiClient === online.aiAPI)
        #expect(session(online: true, appleIntelligence: true, defaults: defaults).aiProvider == .cloud)
        // Offline the cloud can't answer, so Apple Intelligence does.
        let offline = session(online: false, appleIntelligence: true, defaults: defaults)
        #expect(offline.aiClient === offline.appleIntelligence)
    }
}

@Suite struct LegalDocumentTests {
    @Test func theLegalDocumentIsDecodedFromTheApi() async throws {
        let (session, transport) = makeSession(["/api/auth/legal/terms": (200, legalJson)])

        let document = try await session.authAPI.legalDocument("terms")

        #expect(transport.paths == ["/api/auth/legal/terms"])
        #expect(document.version == "v1")
        #expect(document.title == "Terms of Service")
        #expect(document.sections == [LegalSection(heading: "1. Agreement", body: "Hello")])
    }

    @Test func onlyTheTermsAndThePrivacyPolicyHaveARoute() {
        #expect(LegalDocumentRoute(type: "terms") != nil)
        #expect(LegalDocumentRoute(type: "privacy") != nil)
        #expect(LegalDocumentRoute(type: "cookies") == nil)
    }
}
