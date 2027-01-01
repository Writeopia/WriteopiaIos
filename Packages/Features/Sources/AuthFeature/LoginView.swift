import AuthenticationServices
import Observation
import SwiftUI
import WrAuthCore
import WrDesign
import WrModels
import WrNetwork
import WrTheme

@Observable
final class LoginViewModel {
    var email = ""
    var password = ""
    private(set) var isLoading = false
    private(set) var isGoogleLoading = false
    private(set) var isAppleLoading = false
    private(set) var errorMessage: String?
    /// The first sign-in with Google or Apple, asking for a username and the Terms.
    var externalSignUp: ExternalSignUpViewModel?
    /// The Terms of Service, opened from the notice under the sign-in buttons.
    var legalDocument: LegalDocumentRoute?
    /// The nonce of the Sign in with Apple request on screen, checked by the backend after.
    private var appleNonce: AppleSignInNonce?

    private let session: any AuthSession
    private let dependencies: AuthDependencies
    private let googleTokens: GoogleTokenExchanger

    init(session: any AuthSession, dependencies: AuthDependencies, googleTokens: GoogleTokenExchanger = GoogleTokenExchanger()) {
        self.session = session
        self.dependencies = dependencies
        self.googleTokens = googleTokens
    }

    var isGoogleAvailable: Bool { GoogleOAuthConfig.isConfigured }

    /// Apple's page opens in the browser instead of Apple's sheet (the Mac build published
    /// outside the App Store).
    var signsInWithAppleInBrowser: Bool { dependencies.appleSignInInBrowser }

    /// A sign-in of any kind is running: the others wait.
    var isBusy: Bool { isLoading || isGoogleLoading || isAppleLoading }

    var canLogIn: Bool {
        FieldValidator.isValidEmail(email) && !password.isEmpty && !isBusy
    }

    func loadLegalDocument(_ type: String) async throws -> LegalDocument {
        try await dependencies.authAPI.legalDocument(type)
    }

    func logIn() async {
        guard canLogIn else { return }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            switch try await dependencies.authAPI.login(email: email, password: password) {
            case .loggedIn(let user):
                await session.loggedIn(user)
            case .emailNotConfirmed(let user):
                try? await dependencies.authAPI.resendConfirmation(email: user.email)
                session.needsEmailConfirmation(email: user.email)
            }
        } catch let error as AuthError {
            errorMessage = error.userMessage
        } catch {
            errorMessage = error.userMessage
        }
    }

    /// Opens Google's page in a browser session, exchanges the code it sends back for an ID token
    /// and signs in with it. `authenticate` opens the page and returns the redirect URL (the
    /// SwiftUI `WebAuthenticationSession`, replaced in tests).
    func signInWithGoogle(
        authorization: GoogleAuthorization = GoogleAuthorization(),
        authenticate: (_ url: URL, _ callbackScheme: String) async throws -> URL
    ) async {
        guard !isBusy else { return }

        isGoogleLoading = true
        errorMessage = nil
        defer { isGoogleLoading = false }

        do {
            let callback: URL
            do {
                callback = try await authenticate(authorization.url, GoogleOAuthConfig.callbackScheme)
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                throw GoogleSignInError.cancelled
            }

            let code = try authorization.code(from: callback)
            let idToken = try await googleTokens.idToken(code: code, authorization: authorization)

            switch try await dependencies.authAPI.loginWithGoogle(idToken: idToken) {
            case .loggedIn(let user):
                await session.loggedIn(user)
            case .signUpRequired(let signUp):
                externalSignUp = ExternalSignUpViewModel(signUp: .google(signUp), session: session, dependencies: dependencies)
            }
        } catch GoogleSignInError.cancelled {
            // The user closed Google's page.
        } catch is CancellationError {
            // "Cancel" or "Open browser again" on the waiting screen stopped this attempt.
        } catch let error as AuthError {
            errorMessage = error.userMessage
        } catch is GoogleSignInError {
            errorMessage = AuthError.googleSignInFailed.userMessage
        } catch {
            errorMessage = error.userMessage
        }
    }

    /// Sets up the Sign in with Apple request: the name and the email, and a new nonce.
    func prepareAppleRequest(_ request: ASAuthorizationAppleIDRequest, nonce: AppleSignInNonce = AppleSignInNonce()) {
        appleNonce = nonce
        request.requestedScopes = [.fullName, .email]
        request.nonce = nonce.hashed
    }

    /// What Apple's sheet answered: a credential to sign in with, or the user closing it.
    func completeApple(_ result: Result<ASAuthorization, any Error>) async {
        switch result {
        case .success(let authorization):
            guard let appleID = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let credential = AppleCredential(appleID)
            else {
                errorMessage = AuthError.appleSignInFailed.userMessage
                return
            }
            await signInWithApple(credential)
        case .failure(let error as ASAuthorizationError) where error.code == .canceled:
            // The user closed Apple's sheet.
            break
        case .failure:
            errorMessage = AuthError.appleSignInFailed.userMessage
        }
    }

    /// Signs in with Apple's credential and the nonce of its request.
    func signInWithApple(_ credential: AppleCredential) async {
        guard !isBusy else { return }
        guard let nonce = appleNonce else {
            errorMessage = AuthError.appleSignInFailed.userMessage
            return
        }

        isAppleLoading = true
        errorMessage = nil
        appleNonce = nil
        defer { isAppleLoading = false }

        do {
            try await logInWithApple(credential, nonce: nonce)
        } catch let error as AuthError {
            errorMessage = error.userMessage
        } catch {
            errorMessage = error.userMessage
        }
    }

    /// Opens Apple's page in a browser session, reads the answer the relay sends back and signs
    /// in with it. `authenticate` opens the page and returns the redirect URL (the SwiftUI
    /// `WebAuthenticationSession`, replaced in tests).
    func signInWithAppleInBrowser(
        authorization: AppleWebAuthorization = AppleWebAuthorization(),
        authenticate: (_ url: URL, _ callbackScheme: String) async throws -> URL
    ) async {
        guard !isBusy else { return }

        isAppleLoading = true
        errorMessage = nil
        defer { isAppleLoading = false }

        do {
            let callback: URL
            do {
                callback = try await authenticate(authorization.url, AppleWebSignInConfig.callbackScheme)
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                throw AppleWebSignInError.cancelled
            }
            try await logInWithApple(authorization.credential(from: callback), nonce: authorization.nonce)
        } catch AppleWebSignInError.cancelled {
            // The user closed Apple's page.
        } catch is CancellationError {
            // "Cancel" or "Open browser again" on the waiting screen stopped this attempt.
        } catch let error as AuthError {
            errorMessage = error.userMessage
        } catch is AppleWebSignInError {
            errorMessage = AuthError.appleSignInFailed.userMessage
        } catch {
            errorMessage = error.userMessage
        }
    }

    private func logInWithApple(_ credential: AppleCredential, nonce: AppleSignInNonce) async throws {
        let result = try await dependencies.authAPI.loginWithApple(
            identityToken: credential.identityToken,
            authorizationCode: credential.authorizationCode,
            nonce: nonce.raw,
            name: credential.name
        )
        switch result {
        case .loggedIn(let user):
            await session.loggedIn(user)
        case .signUpRequired(let signUp):
            externalSignUp = ExternalSignUpViewModel(signUp: .apple(signUp), session: session, dependencies: dependencies)
        }
    }
}

struct LoginView: View {
    @State private var viewModel: LoginViewModel
    @FocusState private var focusedField: Field?
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.colorScheme) private var colorScheme
    /// The sign-in running in the browser (Google, or Apple in the Mac build outside the App
    /// Store), so the waiting screen can stop or restart it.
    @State private var browserTask: Task<Void, Never>?
    @State private var browserProvider: BrowserProvider = .google
    private let session: any AuthSession
    private let dependencies: AuthDependencies
    private let navigate: (LoginDestination) -> Void

    private enum Field {
        case email
        case password
    }

    /// Whose page is open in the browser.
    private enum BrowserProvider {
        case google
        case apple
    }

    init(session: any AuthSession, dependencies: AuthDependencies, navigate: @escaping (LoginDestination) -> Void) {
        self.session = session
        self.dependencies = dependencies
        self.navigate = navigate
        _viewModel = State(initialValue: LoginViewModel(session: session, dependencies: dependencies))
    }

    var body: some View {
        AdaptiveOnboardingScreen(width: 440, back: ("Choose space", session.switchSpace)) {
            if isWaitingForBrowser && Self.showsBrowserWaiting {
                browserWaiting
            } else {
                form
            }
        }
        .animation(.default, value: viewModel.errorMessage)
        .animation(.default, value: isWaitingForBrowser)
        .sheet(item: $viewModel.externalSignUp) { signUp in
            ExternalSignUpView(viewModel: signUp) { viewModel.externalSignUp = nil }
        }
    }

    /// A page of Google, or of Apple in the browser, is open.
    private var isWaitingForBrowser: Bool {
        viewModel.isGoogleLoading || (viewModel.isAppleLoading && viewModel.signsInWithAppleInBrowser)
    }

    /// The Mac opens the page in the browser, so the window says to go there. iOS shows Google's
    /// page in a sheet over the app, so the form stays and the button spins.
    private static var showsBrowserWaiting: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// "Continue in your browser": shown while the page is open, in place of the form.
    private var browserWaiting: some View {
        let apple = browserProvider == .apple
        return VStack(alignment: .leading, spacing: WrTheme.Space.s300) {
            VStack(alignment: .leading, spacing: WrTheme.Space.s200 + WrTheme.Space.s50) {
                WrBrandMark()
                WrTitleBlock(
                    eyebrow: "Open space",
                    title: "Continue in your browser",
                    subtitle: apple
                        ? "We opened Apple in your browser. Finish signing in there and Writeopia picks up right where you left off."
                        : "We opened Google in your browser. Finish signing in there and Writeopia picks up right where you left off.",
                    eyebrowColor: WrTheme.Colors.accent
                )
            }

            WrStatusBanner(apple ? "Waiting for Apple…" : "Waiting for Google…")
                .accessibilityIdentifier(apple ? "login.apple.waiting" : "login.google.waiting")

            VStack(spacing: WrTheme.Space.s100) {
                WrButton("Open browser again", kind: .secondary, fillsWidth: true, action: restartBrowser)
                    .accessibilityIdentifier(apple ? "login.apple.reopen" : "login.google.reopen")
                WrButton("Cancel", kind: .ghost, fillsWidth: true, action: cancelBrowser)
                    .accessibilityIdentifier(apple ? "login.apple.cancel" : "login.google.cancel")
            }
        }
    }

    private var form: some View {
            VStack(alignment: .leading, spacing: WrTheme.Space.s200) {
                // Figma: 20 pt between the mark and the eyebrow.
                WrBrandMark()
                    .padding(.bottom, WrTheme.Space.s50)
                    // On a small phone (SE) it goes while the keyboard is up, rather than scroll
                    // under the bar.
                    .wrHiddenWhenCrowdedByKeyboard()

                WrTitleBlock(
                    eyebrow: "Open space",
                    title: "Welcome back",
                    subtitle: "Sign in to sync your documents across devices.",
                    eyebrowColor: WrTheme.Colors.accent
                )
                .padding(.bottom, WrTheme.Space.s100)

                AuthField("Email") {
                    WrTextField("Email", text: $viewModel.email, systemImage: "envelope", kind: .username)
                        .focused($focusedField, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .password }
                        .accessibilityIdentifier("login.email")
                }

                AuthField("Password") {
                    WrTextField("Password", text: $viewModel.password, systemImage: "lock", kind: .password)
                        .focused($focusedField, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(logIn)
                        .accessibilityIdentifier("login.password")
                } trailing: {
                    AuthLinkButton("Forgot password?") { navigate(.forgotPassword) }
                        .accessibilityIdentifier("login.forgotPassword")
                }

                WrErrorText(viewModel.errorMessage)

                WrPrimaryButton("Sign in", isLoading: viewModel.isLoading, action: logIn)
                    .disabled(!viewModel.canLogIn)
                    .accessibilityIdentifier("login.submit")
                    .wrKeyboardAnchor()

                orDivider

                // Apple's button first: App Review asks it to be at least as prominent as
                // the other sign-ins. The two sign-ins are one group, closer than the form.
                VStack(spacing: WrTheme.Space.s100) {
                    appleButton

                    if viewModel.isGoogleAvailable {
                        GoogleSignInButton(isLoading: viewModel.isGoogleLoading, action: signInWithGoogle)
                            .disabled(viewModel.isBusy)
                            .accessibilityIdentifier("login.google")
                    }
                }

                legalNotice

                HStack(spacing: WrTheme.Space.s50) {
                    Text("New to Writeopia?")
                        .foregroundStyle(WrTheme.Colors.textTertiary)
                    AuthLinkButton(action: { navigate(.register) }) {
                        Text("Create an account")
                            .fontWeight(.semibold)
                    }
                    .accessibilityIdentifier("login.register")
                }
                .wrTextStyle(.bodySmall)
                .frame(maxWidth: .infinity)
                .padding(.top, WrTheme.Space.s100)
            }
    }

    /// "By continuing, you acknowledge… our Terms of Service and Privacy Policy." The links are
    /// markdown in the translated string: the Terms open in a sheet, the Privacy Policy on
    /// writeopia.io in the browser.
    private var legalNotice: some View {
        Text("By continuing, you acknowledge that you have read and agree to our [Terms of Service](writeopia://legal/terms) and [Privacy Policy](https://writeopia.io/privacy).")
            .wrTextStyle(.bodySmall)
            .foregroundStyle(WrTheme.Colors.textTertiary)
            .tint(WrTheme.Colors.textLink)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, WrTheme.Space.s100)
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == "writeopia", url.host == "legal",
                      let route = LegalDocumentRoute(type: url.lastPathComponent) else {
                    return .systemAction
                }
                viewModel.legalDocument = route
                return .handled
            })
            .accessibilityIdentifier("login.legalNotice")
            .sheet(item: $viewModel.legalDocument) { route in
                LegalDocumentView(type: route.type) { type in
                    try await viewModel.loadLegalDocument(type)
                }
            }
    }

    /// Apple's own button (its look is Apple's to set), in the size of the buttons around it.
    private var appleButton: some View {
        nativeAppleButton
            .frame(maxWidth: .infinity)
            .frame(height: WrTheme.Size.controlLg)
            .clipShape(RoundedRectangle(cornerRadius: WrTheme.Radius.md, style: .continuous))
            .overlay {
                if viewModel.isAppleLoading { WrSpinner() }
            }
            .disabled(viewModel.isBusy)
            // A new identity when the scheme changes: the button keeps the style it was made with.
            .id(colorScheme)
            .accessibilityIdentifier("login.apple")
    }

    #if os(macOS)
    /// On the Mac, `SignInWithAppleButton` keeps its own height (about 30 pt) whatever its frame,
    /// so it looks shorter than the buttons around it, with a small logo. AppKit's button fills it.
    private var nativeAppleButton: some View {
        var onTap: (() -> Void)?
        if viewModel.signsInWithAppleInBrowser {
            onTap = { signInWithAppleInBrowser() }
        }
        return MacAppleSignInButton(
            isDark: colorScheme == .dark,
            onTap: onTap,
            onRequest: { request in
                focusedField = nil
                viewModel.prepareAppleRequest(request)
            },
            onCompletion: { result in
                Task { await viewModel.completeApple(result) }
            }
        )
    }
    #else
    private var nativeAppleButton: some View {
        SignInWithAppleButton(.continue) { request in
            focusedField = nil
            viewModel.prepareAppleRequest(request)
        } onCompletion: { result in
            Task { await viewModel.completeApple(result) }
        }
        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
    }
    #endif

    private func logIn() {
        focusedField = nil
        Task { await viewModel.logIn() }
    }

    private func signInWithGoogle() {
        focusedField = nil
        startBrowser(.google, after: nil)
    }

    private func signInWithAppleInBrowser() {
        focusedField = nil
        startBrowser(.apple, after: nil)
    }

    /// Stops the attempt running and opens the page again once it has stopped.
    private func restartBrowser() {
        let running = browserTask
        running?.cancel()
        startBrowser(browserProvider, after: running)
    }

    private func cancelBrowser() {
        browserTask?.cancel()
    }

    private func startBrowser(_ provider: BrowserProvider, after previous: Task<Void, Never>?) {
        browserProvider = provider
        browserTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let authenticate: (URL, String) async throws -> URL = { url, scheme in
                try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: scheme)
            }
            switch provider {
            case .google: await viewModel.signInWithGoogle(authenticate: authenticate)
            case .apple: await viewModel.signInWithAppleInBrowser(authenticate: authenticate)
            }
        }
    }

    private var orDivider: some View {
        HStack(spacing: WrTheme.Space.s150) {
            WrDivider()
            Text("or")
                .wrTextStyle(.bodySmall)
                .foregroundStyle(WrTheme.Colors.textTertiary)
            WrDivider()
        }
        .padding(.vertical, WrTheme.Space.s50)
    }
}

/// "Continue with Google", bordered so it stays second to the email sign-in.
struct GoogleSignInButton: View {
    let isLoading: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: WrTheme.Space.s100) {
                if isLoading {
                    WrSpinner()
                } else {
                    GoogleLogo()
                        .frame(width: 16, height: 16)
                }
                Text("Continue with Google")
            }
        }
        .buttonStyle(WrButtonStyle(kind: .secondary, size: .large, fillsWidth: true))
    }
}

#if os(macOS)
/// AppKit's "Continue with Apple" button, which fills the frame it is given (its logo and title
/// grow with it), running the request like `SignInWithAppleButton` does.
struct MacAppleSignInButton: NSViewRepresentable {
    let isDark: Bool
    /// When set, the button only calls it (Sign in with Apple through the browser), and Apple's
    /// sheet, which needs the Sign in with Apple capability, never opens.
    var onTap: (() -> Void)? = nil
    let onRequest: (ASAuthorizationAppleIDRequest) -> Void
    let onCompletion: (Result<ASAuthorization, any Error>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(
            authorizationButtonType: .continue,
            authorizationButtonStyle: isDark ? .white : .black
        )
        button.cornerRadius = WrTheme.Radius.md
        button.target = context.coordinator
        button.action = #selector(Coordinator.signIn(_:))
        return button
    }

    func updateNSView(_ button: ASAuthorizationAppleIDButton, context: Context) {
        context.coordinator.parent = self
        button.isEnabled = context.environment.isEnabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ASAuthorizationAppleIDButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 280, height: proposal.height ?? WrTheme.Size.controlLg)
    }

    final class Coordinator: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
        var parent: MacAppleSignInButton
        /// Kept until Apple's sheet answers: the controller doesn't keep itself.
        private var controller: ASAuthorizationController?
        private weak var window: NSWindow?

        init(_ parent: MacAppleSignInButton) {
            self.parent = parent
        }

        @objc func signIn(_ sender: NSView) {
            if let onTap = parent.onTap {
                onTap()
                return
            }
            window = sender.window
            let request = ASAuthorizationAppleIDProvider().createRequest()
            parent.onRequest(request)
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            self.controller = controller
            controller.performRequests()
        }

        func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
            self.controller = nil
            parent.onCompletion(.success(authorization))
        }

        func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) {
            self.controller = nil
            parent.onCompletion(.failure(error))
        }

        func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
            window ?? NSApplication.shared.keyWindow ?? ASPresentationAnchor()
        }
    }
}
#endif
