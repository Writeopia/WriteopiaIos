import Foundation
import Observation
import WrAI
import WrAuthCore
import WrBilling
import WrLocalAI
import WrModels
import WrNetwork
import WrPersistenceCore
import WrStorage
import WorkspaceAssistantFeature

/// The session as the sign-in flow sees it: the steps it moves the app through (space, sign-in,
/// email confirmation, workspace, paywall, the private space's setup) and the state they use.
/// `any AuthSession` conforms in the app, so this feature doesn't depend on `WrSession`. A protocol,
/// not a struct of values, because the flow changes the session and follows it as it changes.
public protocol AuthSession: AnyObject, Observable {
    var user: User? { get }
    var workspace: Workspace? { get }
    var subscription: SubscriptionStatus? { get }
    var aiProvider: AiProvider { get set }
    /// The folder the private space is kept in; nil for the default one.
    var privateSpaceFolder: URL? { get }

    var documents: DocumentsRepository { get }
    var localAiConfig: LocalAiConfigController { get }

    func chooseOfflineSpace()
    func chooseOnlineSpace()
    func advanceOfflineSetup()
    func retreatOfflineSetup()
    func switchSpace()
    func setPrivateSpaceFolder(_ url: URL?) throws
    func loggedIn(_ user: User) async
    func checkSubscription() async throws -> SubscriptionStatus
    func needsEmailConfirmation(email: String)
    func cancelEmailConfirmation()
    func select(workspace: Workspace)
    func workspaceSynced()
    func updateUser(_ user: User)
    func logout() async
}

/// The backend services the sign-in flow calls, built by the app.
public struct AuthDependencies {
    public let authAPI: AuthAPI
    public let billingAPI: BillingAPI
    public let workspacesAPI: WorkspacesAPI
    /// The AI interview behind "New workspace", and where each user's interview is kept.
    public let workspaceInterviewAPI: any WorkspaceInterviewAPI
    public let workspaceInterviews: any WorkspaceInterviewStore
    /// The App Store, where the paywall sells the subscription; nil where it isn't sold (tests).
    public let appStore: AppStorePurchases?
    /// Stripe Checkout in the browser, where the paywall sells the subscription in the Mac build
    /// published outside the App Store; nil elsewhere. Never set together with `appStore`.
    public let stripe: (any StripeCheckout)?
    /// Sign in with Apple through the browser, in the Mac build published outside the App Store,
    /// which may not have the Sign in with Apple capability; Apple's own sheet elsewhere.
    public let appleSignInInBrowser: Bool

    public init(
        authAPI: AuthAPI,
        billingAPI: BillingAPI,
        workspacesAPI: WorkspacesAPI,
        workspaceInterviewAPI: any WorkspaceInterviewAPI,
        workspaceInterviews: any WorkspaceInterviewStore,
        appStore: AppStorePurchases? = nil,
        stripe: (any StripeCheckout)? = nil,
        appleSignInInBrowser: Bool = false
    ) {
        self.authAPI = authAPI
        self.billingAPI = billingAPI
        self.workspacesAPI = workspacesAPI
        self.workspaceInterviewAPI = workspaceInterviewAPI
        self.workspaceInterviews = workspaceInterviews
        self.appStore = appStore
        self.stripe = appStore == nil ? stripe : nil
        self.appleSignInInBrowser = appleSignInInBrowser
    }
}

public extension AuthDependencies {
    /// The workspace assistant on the backend of `client`, its interviews kept in `preferences`.
    init(
        authAPI: AuthAPI,
        billingAPI: BillingAPI,
        workspacesAPI: WorkspacesAPI,
        client: APIClient,
        preferences: Preferences,
        appStore: AppStorePurchases? = nil,
        stripe: (any StripeCheckout)? = nil,
        appleSignInInBrowser: Bool = false
    ) {
        self.init(
            authAPI: authAPI,
            billingAPI: billingAPI,
            workspacesAPI: workspacesAPI,
            workspaceInterviewAPI: WorkspaceInterviewService(client: client),
            workspaceInterviews: PreferencesWorkspaceInterviewStore(preferences: preferences),
            appStore: appStore,
            stripe: stripe,
            appleSignInInBrowser: appleSignInInBrowser
        )
    }
}
