#if os(macOS)
import ClaudeCodeFeature
import GlobalShellFeature
import SwiftUI
import WrModels
import WrNavigation
import WrPersistenceCore

/// What the Mac window needs from the app: the open workspace, the side menu and the screens of
/// the features. The app builds the screens; the flow only puts them in the window.
public struct WideScreenDependencies<DocumentsScreen: View, SearchScreen: View, SettingsScreen: View> {
    /// Nil without a workspace; the tabs are saved per workspace.
    public let workspaceId: String?
    /// Where a restored or new tab finds its place.
    public let documents: DocumentsRepository
    public let shell: GlobalShellDependencies
    /// What Claude Code writes through, read each time it writes; nil while there is no workspace.
    public let claudeCode: () -> ClaudeCodeDependencies?
    /// The Documents tab; the router is the tab's, shared with the side menu.
    public let documentsScreen: (DocumentsRouter) -> DocumentsScreen
    public let searchScreen: () -> SearchScreen
    /// The settings; the closure shows a document they created.
    public let settingsScreen: (@escaping (WrDocument) -> Void) -> SettingsScreen

    public init(
        workspaceId: String?,
        documents: DocumentsRepository,
        shell: GlobalShellDependencies,
        claudeCode: @escaping () -> ClaudeCodeDependencies?,
        documentsScreen: @escaping (DocumentsRouter) -> DocumentsScreen,
        searchScreen: @escaping () -> SearchScreen,
        settingsScreen: @escaping (@escaping (WrDocument) -> Void) -> SettingsScreen
    ) {
        self.workspaceId = workspaceId
        self.documents = documents
        self.shell = shell
        self.claudeCode = claudeCode
        self.documentsScreen = documentsScreen
        self.searchScreen = searchScreen
        self.settingsScreen = settingsScreen
    }
}
#endif
