import Observation
import SwiftUI
import WrAuthCore
import WrDesign
import WrNetwork
import WrTheme

@Observable
final class EmailConfirmationViewModel {
    let email: String
    var code = ""
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var infoMessage: String?
    private(set) var resendCooldown = 0

    private let session: any AuthSession
    private let dependencies: AuthDependencies
    private var cooldownTask: Task<Void, Never>?

    init(email: String, session: any AuthSession, dependencies: AuthDependencies) {
        self.email = email
        self.session = session
        self.dependencies = dependencies
    }

    var canConfirm: Bool { code.count >= 4 && !isLoading }

    func confirm() async {
        guard canConfirm else { return }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            switch try await dependencies.authAPI.confirmEmail(email: email, code: code) {
            case .loggedIn(let user):
                await session.loggedIn(user)
            case .emailNotConfirmed:
                errorMessage = AuthError.invalidCode.userMessage
            }
        } catch let error as AuthError {
            errorMessage = error.userMessage
        } catch {
            errorMessage = error.userMessage
        }
    }

    func resend() async {
        guard resendCooldown == 0 else { return }

        errorMessage = nil
        do {
            try await dependencies.authAPI.resendConfirmation(email: email)
            infoMessage = String(localized: "We sent a new code to \(email).")
            startCooldown()
        } catch {
            errorMessage = error.userMessage
        }
    }

    func cancel() {
        session.cancelEmailConfirmation()
    }

    private func startCooldown() {
        cooldownTask?.cancel()
        resendCooldown = 60
        cooldownTask = Task { [weak self] in
            while let self, self.resendCooldown > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                self.resendCooldown -= 1
            }
        }
    }
}

public struct EmailConfirmationView: View {
    @State private var viewModel: EmailConfirmationViewModel

    public init(email: String, session: any AuthSession, dependencies: AuthDependencies) {
        _viewModel = State(initialValue: EmailConfirmationViewModel(email: email, session: session, dependencies: dependencies))
    }

    @FocusState private var isFocused: Bool

    public var body: some View {
        NavigationStack {
            AuthStepScreen(
                title: "Confirm your email",
                subtitle: Text("Enter the code we sent to \(viewModel.email)."),
                back: ("Back to sign in", viewModel.cancel)
            ) {
                AuthField("Confirmation code") {
                    WrTextField("Confirmation code", text: $viewModel.code, systemImage: "number", kind: .code)
                        .focused($isFocused)
                        .submitLabel(.done)
                        .onSubmit(confirm)
                        .accessibilityIdentifier("confirm.code")
                } trailing: {
                    ResendButton(cooldown: viewModel.resendCooldown) {
                        Task { await viewModel.resend() }
                    }
                }

                WrErrorText(viewModel.errorMessage)

                if let info = viewModel.infoMessage {
                    Text(info)
                        .wrTextStyle(.bodySmall)
                        .foregroundStyle(WrTheme.Colors.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } footer: {
                WrPrimaryButton("Confirm", isLoading: viewModel.isLoading, action: confirm)
                    .disabled(!viewModel.canConfirm)
                    .accessibilityIdentifier("confirm.submit")
            }
            .defaultFocus($isFocused, true)
            .animation(.default, value: viewModel.errorMessage)
        }
    }

    private func confirm() {
        guard viewModel.canConfirm else { return }
        isFocused = false
        Task { await viewModel.confirm() }
    }
}
