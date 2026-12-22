import Foundation
import Observation
import WrAI
import WrAuthCore
import WrBilling
import WrDocuments
import WrGenAI
import WrLocalAI
import WrModels
import WrPersistenceCore

/// The session as the settings see it: who is signed in, the open space and workspace, what the
/// settings change in them, and the state of the open space. `any SettingsSession` conforms in the app,
/// so the settings don't depend on `WrSession`. A protocol, not a struct of values like the other
/// features get, because the settings change these and show the changes as they happen.
public protocol SettingsSession: AnyObject, Observable {
    var isOnline: Bool { get }
    var spaceType: SpaceType? { get }
    var user: User? { get }
    var workspace: Workspace? { get }
    /// The folder of the computer the workspace is kept in as JSON files (the Mac).
    var workspaceFolder: URL? { get }
    /// The folder the private space is kept in; nil for the default one.
    var privateSpaceFolder: URL? { get }
    var colorTheme: ColorTheme { get set }
    var aiProvider: AiProvider { get set }
    var canResyncWorkspace: Bool { get }

    var documents: DocumentsRepository { get }
    var localAiConfig: LocalAiConfigController { get }
    var workspaceFolderSync: WorkspaceFolderSync? { get }

    func signIn()
    func switchSpace()
    func changeWorkspace()
    func select(workspace: Workspace)
    func setWorkspaceFolder(_ url: URL?) throws
    func setPrivateSpaceFolder(_ url: URL?) throws
    func updateUser(_ user: User)
    func eraseAndResyncWorkspace() async throws
    func logout() async
    func deleteAccount() async throws
    /// Deletes the open workspace for all its members, then goes back to the workspace picker.
    func deleteWorkspace() async throws
}

/// The backend services the settings call, built by the app.
public struct SettingsDependencies {
    public let authAPI: AuthAPI
    /// The subscription and the payments, in the account settings.
    public let billingAPI: BillingAPI
    public let workspacesAPI: WorkspacesAPI
    /// The usage of the cloud AI.
    public let aiAPI: AiAPI
    /// The header pictures of the workspace; nil outside an online workspace.
    public let headerImages: HeaderImagesAPI?

    public init(
        authAPI: AuthAPI,
        billingAPI: BillingAPI,
        workspacesAPI: WorkspacesAPI,
        aiAPI: AiAPI,
        headerImages: HeaderImagesAPI?
    ) {
        self.authAPI = authAPI
        self.billingAPI = billingAPI
        self.workspacesAPI = workspacesAPI
        self.aiAPI = aiAPI
        self.headerImages = headerImages
    }
}
