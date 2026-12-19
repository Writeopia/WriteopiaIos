import Observation
import SwiftUI
import WrAuthCore
import WrDesign
import WrModels
import WrNetwork
import WrTheme

/// The first sign-in with Google or Apple of someone with no Writeopia account yet, as the
/// backend answered it.
enum ExternalSignUp: Equatable {
    case google(GoogleSignUp)
    case apple(AppleSignUp)

    var email: String {
        switch self {
        case .google(let signUp): signUp.email
        case .apple(let signUp): signUp.email
        }
    }

    var suggestedUsername: String {
        switch self {
        case .google(let signUp): signUp.suggestedUsername
        case .apple(let signUp): signUp.suggestedUsername
        }
    }

    /// The token sent back to create the account; unique to this sign-in.
    var token: String {
        switch self {
        case .google(let signUp): signUp.idToken
        case .apple(let signUp): signUp.signUpToken
        }
    }
}

/// The first sign-in with Google or Apple: the username of the new account (the backend's
/// suggestion to start with) and the agreement to the Terms and the Privacy Policy.
@Observable
final class ExternalSignUpViewModel: Identifiable {
    let signUp: ExternalSignUp
    var username: String
    var termsAccepted = false
    var legalDocument: LegalDocumentRoute?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var usernameTaken = false

    private let session: any AuthSession
    private let dependencies: AuthDependencies

    init(signUp: ExternalSignUp, session: any AuthSession, dependencies: AuthDependencies) {
        self.signUp = signUp
        self.session = session
        self.dependencies = dependencies
        username = signUp.suggestedUsername
    }

    var id: String { signUp.token }

    var usernameHint: String? {
        if usernameTaken {
            return String(localized: "This username is already taken.")
        }
        guard !username.isEmpty, !FieldValidator.isValidUsername(username) else { return nil }
        return String(localized: "3 to 30 letters, numbers, - or _")
    }

    var canCreate: Bool {
        FieldValidator.isValidUsername(trimmedUsername) && termsAccepted && !usernameTaken && !isLoading
    }

    private var trimmedUsername: String { username.trimmingCharacters(in: .whitespaces) }

    private var failedMessage: String {
        switch signUp {
        case .google: AuthError.googleSignInFailed.userMessage
        case .apple: AuthError.appleSignInFailed.userMessage
        }
    }

    func usernameChanged() {
        usernameTaken = false
    }

    func loadLegalDocument(_ type: String) async throws -> LegalDocument {
        try await dependencies.authAPI.legalDocument(type)
    }

    /// Creates the account with the chosen username and the Terms as served now. True once signed in.
    func create() async -> Bool {
        guard canCreate else { return false }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            // The version of the texts the user agreed to is the one served right now: the
            // backend refuses an older one.
            let legal = try await dependencies.authAPI.legalDocument(LegalDocumentRoute.terms.type)

            // Sent with a username, the backend makes the account or says why not: never
            // `.signUpRequired` again.
            let user: User?
            switch signUp {
            case .google(let google):
                let result = try await dependencies.authAPI.loginWithGoogle(
                    idToken: google.idToken,
                    username: trimmedUsername,
                    acceptedLegalVersion: legal.version
                )
                if case .loggedIn(let loggedIn) = result { user = loggedIn } else { user = nil }
            case .apple(let apple):
                let result = try await dependencies.authAPI.completeAppleSignUp(
                    signUpToken: apple.signUpToken,
                    username: trimmedUsername,
                    acceptedLegalVersion: legal.version
                )
                if case .loggedIn(let loggedIn) = result { user = loggedIn } else { user = nil }
            }

            if let user {
                await session.loggedIn(user)
                return true
            }
            errorMessage = failedMessage
        } catch AuthError.usernameTaken {
            usernameTaken = true
        } catch let error as AuthError {
            errorMessage = error.userMessage
        } catch {
            errorMessage = error.userMessage
        }
        return false
    }
}

struct ExternalSignUpView: View {
    @Bindable var viewModel: ExternalSignUpViewModel
    let onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: WrTheme.Space.s200) {
                    WrBrandMark()
                        .padding(.bottom, WrTheme.Space.s50)

                    WrTitleBlock(
                        eyebrow: "Open space",
                        title: "Choose your username",
                        eyebrowColor: WrTheme.Colors.accent
                    )
                    Text("This is the first time \(viewModel.signUp.email) signs in to Writeopia. Pick a username to create your account.")
                        .wrTextStyle(.bodyMedium)
                        .foregroundStyle(WrTheme.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, WrTheme.Space.s100)

                    AuthField("Username") {
                        VStack(alignment: .leading, spacing: WrTheme.Space.s50) {
                            WrTextField("Username", text: $viewModel.username, systemImage: "at", kind: .email)
                                .focused($isFocused)
                                .submitLabel(.done)
                                .onSubmit { isFocused = false }
                                .accessibilityIdentifier("externalSignUp.username")
                                .onChange(of: viewModel.username) { viewModel.usernameChanged() }
                            AuthFieldHint(text: viewModel.usernameHint)
                        }
                    }

                    TermsAgreementRow(
                        accepted: $viewModel.termsAccepted,
                        disabled: viewModel.isLoading,
                        open: { viewModel.legalDocument = $0 }
                    )

                    WrErrorText(viewModel.errorMessage)

                    // A tall sheet (iPad, Mac): the action right under the form, not across a
                    // gap at the foot of the sheet.
                    if !pinsAction {
                        createButton
                            .padding(.top, WrTheme.Space.s200)
                    }
                }
                .padding(.horizontal, WrTheme.Space.s300)
                .padding(.top, WrTheme.Space.s200)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            // The main action stays at the bottom, above the keyboard on the iPhone.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if pinsAction {
                    createButton
                        .padding(.horizontal, WrTheme.Space.s300)
                        .padding(.vertical, WrTheme.Space.s200)
                        .frame(maxWidth: 520)
                        .frame(maxWidth: .infinity)
                        .background(WrTheme.Colors.bgRaised)
                }
            }
            .background(WrTheme.Colors.bgRaised.ignoresSafeArea())
            .defaultFocus($isFocused, true)
            .animation(.default, value: viewModel.errorMessage)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(viewModel.isLoading)
                }
            }
            .sheet(item: $viewModel.legalDocument) { route in
                LegalDocumentView(type: route.type) { type in
                    try await viewModel.loadLegalDocument(type)
                }
            }
        }
        .interactiveDismissDisabled(viewModel.isLoading)
        #if os(iOS)
        .presentationDetents([.large])
        #else
        .frame(minWidth: 440, minHeight: 420)
        #endif
    }

    private var createButton: some View {
        WrPrimaryButton("Create account", isLoading: viewModel.isLoading) {
            isFocused = false
            Task {
                if await viewModel.create() { onDone() }
            }
        }
        .disabled(!viewModel.canCreate)
        .accessibilityIdentifier("externalSignUp.create")
    }

    /// The iPhone: the action pinned at the bottom, above the keyboard. (The idiom, not the
    /// size class: a sheet on the iPad can report a compact width.)
    private var pinsAction: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }
}
