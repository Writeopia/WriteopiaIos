#if os(iOS)
import GlobalShellFeature
import SwiftUI
import WrModels
import WrNavigation

/// What the iPhone and iPad layout needs from the app: the workspace, the folder tree of the
/// sidebar and the screens of the features. The app builds the screens; the flow only puts them
/// in the tabs.
public struct CompactDependencies<DocumentsScreen: View, SearchScreen: View, SettingsScreen: View> {
    /// The title of the sidebar; nil shows "Documents".
    public let workspaceName: String?
    public let shell: GlobalShellDependencies
    /// The Folders and Favorites tabs; the router is shared with the sidebar's folder tree.
    public let documentsScreen: (DocumentsRouter) -> DocumentsScreen
    public let searchScreen: () -> SearchScreen
    /// The settings; the closure shows a document they created.
    public let settingsScreen: (@escaping (WrDocument) -> Void) -> SettingsScreen

    public init(
        workspaceName: String?,
        shell: GlobalShellDependencies,
        documentsScreen: @escaping (DocumentsRouter) -> DocumentsScreen,
        searchScreen: @escaping () -> SearchScreen,
        settingsScreen: @escaping (@escaping (WrDocument) -> Void) -> SettingsScreen
    ) {
        self.workspaceName = workspaceName
        self.shell = shell
        self.documentsScreen = documentsScreen
        self.searchScreen = searchScreen
        self.settingsScreen = settingsScreen
    }
}
#endif
