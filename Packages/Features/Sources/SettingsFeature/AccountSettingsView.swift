import Observation
import SwiftUI
import WrDesign
import WrModels
import WrNetwork
import WrTheme

@Observable
final class AccountSettingsViewModel {
    private(set) var isWorking = false
    var errorMessage: String?
    var passwordChanged = false
    /// The open workspace as the backend lists it, so with the user's role in it now; nil until
    /// the list is loaded.
    private(set) var listedWorkspace: Workspace?

    let session: any SettingsSession
    let dependencies: SettingsDependencies

    init(session: any SettingsSession, dependencies: SettingsDependencies) {
        self.session = session
        self.dependencies = dependencies
    }

    func refreshUser() async {
        guard session.isOnline, let user = try? await dependencies.authAPI.currentUser() else { return }
        session.updateUser(user)
    }

    /// Reads the role of the user in the open workspace again: the one stored when it was picked
    /// may have changed since.
    func refreshWorkspace() async {
        guard session.isOnline, let current = session.workspace,
              let listed = try? await dependencies.workspacesAPI.userWorkspaces()
        else { return }
        listedWorkspace = listed.first { $0.id == current.id }
    }

    /// Only an admin can delete the workspace (the backend checks it too).
    var canDeleteWorkspace: Bool {
        guard let current = session.workspace, current.id != Workspace.localId else { return false }
        return (listedWorkspace?.id == current.id ? listedWorkspace : current)?.isAdmin == true
    }

    func logout() async {
        isWorking = true
        defer { isWorking = false }
        await session.logout()
    }

    func deleteAccount() async {
        isWorking = true
        defer { isWorking = false }

        do {
            try await session.deleteAccount()
        } catch {
            errorMessage = error.userMessage
        }
    }

    func deleteWorkspace() async {
        isWorking = true
        defer { isWorking = false }

        do {
            try await session.deleteWorkspace()
        } catch {
            errorMessage = error.userMessage
        }
    }

    func changePassword(_ password: String) async -> Bool {
        isWorking = true
        defer { isWorking = false }

        do {
            try await dependencies.authAPI.changePassword(newPassword: password)
            passwordChanged = true
            return true
        } catch {
            errorMessage = error.userMessage
            return false
        }
    }
}

struct AccountSettingsView: View {
    @State private var viewModel: AccountSettingsViewModel
    @State private var subscription: ManageSubscriptionModel
    @State private var showManageSubscription = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var showDeleteConfirmation = false
    @State private var showDeleteWorkspaceConfirmation = false
    @State private var showChangePassword = false
    @State private var showLogoutConfirmation = false

    init(session: any SettingsSession, dependencies: SettingsDependencies) {
        _viewModel = State(initialValue: AccountSettingsViewModel(session: session, dependencies: dependencies))
        _subscription = State(initialValue: ManageSubscriptionModel(source: dependencies.billingAPI))
    }

    private var session: any SettingsSession { viewModel.session }

    var body: some View {
        WrForm {
            if session.isOnline {
                onlineSections
            } else {
                offlineSections
            }
        }
        .navigationTitle("Account")
        .disabled(viewModel.isWorking)
        .overlay {
            if viewModel.isWorking {
                ProgressView()
                    .controlSize(.large)
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .task {
            async let user: Void = viewModel.refreshUser()
            async let workspace: Void = viewModel.refreshWorkspace()
            _ = await (user, workspace)
        }
        .task(id: session.isOnline) {
            if session.isOnline { await subscription.load() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await subscription.refreshAfterManaging() } }
        }
        .sheet(isPresented: $showManageSubscription) {
            ManageSubscriptionSheet(model: subscription)
                .wrSheetSize(width: 440, height: 480)
        }
        .sheet(isPresented: $showDeleteConfirmation) {
            DeleteAccountSheet(email: session.user?.email ?? "", subscription: subscription) {
                showDeleteConfirmation = false
                Task { await viewModel.deleteAccount() }
            }
            .wrSheetSize(width: 440, height: subscription.paidWithAppStore ? 520 : 380)
        }
        .sheet(isPresented: $showDeleteWorkspaceConfirmation) {
            DeleteWorkspaceSheet(name: session.workspace?.name ?? "") {
                showDeleteWorkspaceConfirmation = false
                Task { await viewModel.deleteWorkspace() }
            }
            .wrSheetSize(width: 440, height: 400)
        }
        .sheet(isPresented: $showChangePassword) {
            ChangePasswordSheet { password in
                Task {
                    if await viewModel.changePassword(password) {
                        showChangePassword = false
                    }
                }
            }
            .wrSheetSize(width: 440, height: 380)
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .alert("Password changed", isPresented: $viewModel.passwordChanged) {
            Button("OK", role: .cancel) {}
        }
    }

    @ViewBuilder
    private var onlineSections: some View {
        Section("Signed in as") {
            LabeledContent("Name", value: session.user?.name ?? "—")
            LabeledContent("Email", value: session.user?.email ?? "—")
            LabeledContent("Plan") {
                PlanBadge(user: session.user)
            }
            .accessibilityIdentifier("account.plan")
        }

        SubscriptionSection(model: subscription) { showManageSubscription = true }

        Section {
            LabeledContent("Workspace", value: session.workspace?.name ?? "—")
            WrSheetRow("Change workspace", systemImage: "arrow.left.arrow.right") {
                session.changeWorkspace()
            }
            WrSheetRow("Switch space", systemImage: "rectangle.2.swap") {
                session.switchSpace()
            }
            .accessibilityIdentifier("account.switchSpace")
        }

        Section {
            WrSheetRow("Change password", systemImage: "key") {
                showChangePassword = true
            }
            WrSheetRow("Sign out", systemImage: "rectangle.portrait.and.arrow.right") {
                showLogoutConfirmation = true
            }
            .confirmationDialog("Sign out of Writeopia?", isPresented: $showLogoutConfirmation, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    Task { await viewModel.logout() }
                }
            }
        }

        Section {
            if viewModel.canDeleteWorkspace {
                WrSheetRow("Delete workspace", systemImage: "trash", tint: .red) {
                    showDeleteWorkspaceConfirmation = true
                }
                .accessibilityIdentifier("account.deleteWorkspace")
            }
            WrSheetRow("Delete account", systemImage: "trash", tint: .red) {
                showDeleteConfirmation = true
            }
        } header: {
            Text("Danger zone")
        } footer: {
            Text("All your documents in the open space will be deleted.")
        }
    }

    @ViewBuilder
    private var offlineSections: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("You are offline", systemImage: "lock.shield")
                    .font(.headline)
                Text("You're using the private space. Your notes are stored only on this device.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }

        Section {
            WrSheetRow("Sign in", systemImage: "person.crop.circle.badge.checkmark", tint: WrTheme.Colors.accent) {
                session.signIn()
            }
            .accessibilityIdentifier("account.signIn")

            WrSheetRow("Switch space", systemImage: "rectangle.2.swap") {
                session.switchSpace()
            }
            .accessibilityIdentifier("account.switchSpace")
        }
    }
}

private struct DeleteAccountSheet: View {
    let email: String
    /// An App Store subscription goes on charging after the account is deleted: Apple alone can
    /// cancel it, so the sheet says so first (App Review guideline 5.1.1(v)).
    let subscription: ManageSubscriptionModel
    let onConfirm: () -> Void
    @State private var typedEmail = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            WrForm {
                Section {
                    Text("This can't be undone. Your account and all your notes in the open space will be deleted.")
                        .font(.callout.weight(.semibold))
                }
                if subscription.paidWithAppStore {
                    Section {
                        Label(
                            "Your subscription is billed by the App Store and doesn't end with your account. Cancel it in the App Store first, or you'll keep being charged.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.callout)
                        .accessibilityIdentifier("deleteAccount.appStoreWarning")
                        ManageInAppStoreRow(model: subscription)
                    }
                }
                Section {
                    TextField("Email", text: $typedEmail)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                        #endif
                        .autocorrectionDisabled()
                } footer: {
                    Text("Type \(email) to confirm.")
                }
                Section {
                    Button("Delete my account", role: .destructive, action: onConfirm)
                        .disabled(typedEmail.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(email) != .orderedSame)
                }
            }
            .navigationTitle("Are you sure?")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Asks for the name of the workspace before deleting it with everything in it, like the email
/// the account deletion asks for.
private struct DeleteWorkspaceSheet: View {
    let name: String
    let onConfirm: () -> Void
    @State private var typedName = ""
    @Environment(\.dismiss) private var dismiss

    private var matches: Bool {
        !name.isEmpty && typedName.trimmingCharacters(in: .whitespaces) == name.trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        NavigationStack {
            WrForm {
                Section {
                    Text("Every document, folder and presentation of “\(name)” will be deleted, for all its members. This can't be undone.")
                        .font(.callout.weight(.semibold))
                }
                Section {
                    TextField("Workspace name", text: $typedName)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("deleteWorkspace.name")
                } footer: {
                    Text("Type \(name) to confirm.")
                }
                Section {
                    Button("Delete workspace", role: .destructive, action: onConfirm)
                        .disabled(!matches)
                        .accessibilityIdentifier("deleteWorkspace.confirm")
                }
            }
            .navigationTitle("Are you sure?")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ChangePasswordSheet: View {
    let onSave: (String) -> Void
    @State private var password = ""
    @State private var repeatPassword = ""
    @Environment(\.dismiss) private var dismiss

    private var isValid: Bool {
        password.count >= 8 && password == repeatPassword
    }

    var body: some View {
        NavigationStack {
            WrForm {
                Section {
                    SecureField("New password", text: $password)
                        .textContentType(.newPassword)
                    SecureField("Repeat password", text: $repeatPassword)
                        .textContentType(.newPassword)
                } footer: {
                    if !repeatPassword.isEmpty && password != repeatPassword {
                        Text("The passwords don't match.").foregroundStyle(.red)
                    } else {
                        Text("At least 8 characters.")
                    }
                }
            }
            .navigationTitle("Change password")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(password) }
                        .disabled(!isValid)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Premium or free, like the tier shown in the Compose account screen.
struct PlanBadge: View {
    let user: User?

    var body: some View {
        if let plan = user?.planName {
            let isPremium = user?.isPremium == true
            Label(plan, systemImage: isPremium ? "crown.fill" : "person")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isPremium ? WrTheme.Colors.accent : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    (isPremium ? WrTheme.Colors.accent.opacity(0.15) : Color.secondary.opacity(0.12)),
                    in: Capsule()
                )
        } else {
            Text("Unknown")
                .foregroundStyle(.secondary)
        }
    }
}
