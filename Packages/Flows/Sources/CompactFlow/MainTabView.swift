#if os(iOS)
import GlobalShellFeature
import SearchFeature
import SwiftUI
import WrDesign
import WrModels
import WrNavigation

/// The app on the iPhone and the iPad: the tabs, or the sidebar with the folder tree.
public struct MainTabView<DocumentsScreen: View, SearchScreen: View, SettingsScreen: View>: View {
    /// Read in the body, so the tabs follow the session as it changes (another workspace).
    private let dependencies: () -> CompactDependencies<DocumentsScreen, SearchScreen, SettingsScreen>

    public init(dependencies: @escaping () -> CompactDependencies<DocumentsScreen, SearchScreen, SettingsScreen>) {
        self.dependencies = dependencies
    }

    public var body: some View {
        MainLayout(dependencies: dependencies)
            .readsWideLayout()
    }
}

/// A tab of the app. The favorites are in the sidebar only.
private enum MainTab: Hashable {
    case search
    case folders
    case favorites
    case settings
}

/// The tabs as the system draws them: a tab bar on the iPhone; on the iPad a tab bar at the top
/// that opens into a sidebar, like the TV app. The sidebar has the destinations of the side menu
/// of the Compose app, then the folder tree of the workspace.
private struct MainLayout<DocumentsScreen: View, SearchScreen: View, SettingsScreen: View>: View {
    let dependencies: () -> CompactDependencies<DocumentsScreen, SearchScreen, SettingsScreen>
    @Environment(\.isWideLayout) private var isWideLayout
    @State private var selection: MainTab = .folders
    @State private var router = DocumentsRouter()
    @State private var openEditors = OpenEditors()
    /// Set while the folder tree moves the selection to the Folders tab: the tree has routed
    /// the documents itself, so that change mustn't reset them.
    @State private var isOpeningFromTree = false
    /// Grows with every Cmd+F, so the search field takes the cursor (`searchFocusRequest`).
    @State private var searchFocusRequests = 0

    var body: some View {
        let screens = dependencies()
        TabView(selection: $selection) {
            // The search role puts the tab alone at the trailing end of the tab bar, as an icon.
            Tab("Search", systemImage: "magnifyingglass", value: .search, role: .search) {
                screens.searchScreen()
                    .toolbar(tabBarVisibility, for: .tabBar)
            }

            Tab("Folders", systemImage: "folder", value: .folders) {
                documents(screens)
            }

            Tab("Favorites", systemImage: "star", value: .favorites) {
                documents(screens)
            }
            .defaultVisibility(.hidden, for: .tabBar)

            Tab("Settings", systemImage: "gearshape", value: .settings) {
                screens.settingsScreen { document in
                    // The tree flow keeps the router as it is, so the document opens over the root.
                    isOpeningFromTree = true
                    router.reset()
                    selection = .folders
                    router.open(document: document)
                }
                    .toolbar(tabBarVisibility, for: .tabBar)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // The header and the footer are measured by the sidebar in a cell of its own, without
        // the environment of the tab view (seen when the iPad rotates), so they get what they
        // need from here instead of looking it up.
        .tabViewSidebarHeader {
            Text(screens.workspaceName ?? String(localized: "Documents"))
                .font(.headline)
                .lineLimit(1)
        }
        .tabViewSidebarFooter {
            // The tree expands in place, which the rows of a tab section can't do.
            SidebarFolders(router: router, dependencies: screens.shell) {
                isOpeningFromTree = selection != .folders
                selection = .folders
            }
            .padding(.top, 12)
        }
        .environment(\.openEditors, openEditors)
        .environment(\.searchFocusRequest, searchFocusRequests)
        .onChange(of: selection) { _, tab in route(to: tab) }
        .background { searchShortcut }
    }

    /// Cmd+F on a keyboard opens the search from the documents only, like the Compose app: in
    /// the editor the shortcut finds inside the document, and the other screens have no search.
    @ViewBuilder
    private var searchShortcut: some View {
        if selection == .folders || selection == .favorites, !openEditors.isAnyOpen {
            Button("Search") {
                selection = .search
                searchFocusRequests += 1
            }
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// The documents of the workspace. The folders and the favorites are the same navigation;
    /// the tab picked decides where it goes.
    private func documents(_ screens: CompactDependencies<DocumentsScreen, SearchScreen, SettingsScreen>) -> some View {
        screens.documentsScreen(router)
            .toolbar(tabBarVisibility, for: .tabBar)
    }

    /// The editor takes the whole screen in landscape, like the Compose app, so the tab bar and
    /// the sidebar step aside while one is open.
    private var tabBarVisibility: Visibility {
        isWideLayout && openEditors.isAnyOpen ? .hidden : .automatic
    }

    private func route(to tab: MainTab) {
        switch tab {
        case .folders:
            // A tap on the tab shows the root; the tree picked a folder or a document instead.
            if isOpeningFromTree {
                isOpeningFromTree = false
            } else {
                router.reset()
            }
        case .favorites:
            router.openFavorites()
        case .search, .settings:
            break
        }
    }
}
#endif
