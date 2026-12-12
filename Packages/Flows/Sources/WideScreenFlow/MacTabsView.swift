#if os(macOS)
import AppKit
import Combine
import SwiftUI
import WrPersistenceCore

/// The window of the documents once the app is ready: the tab strip over the active tab. The
/// space choice, sign-in and setup screens come before it, so they show no tabs.
public struct MacTabsView<DocumentsScreen: View, SearchScreen: View, SettingsScreen: View>: View {
    @State private var tabs = MacTabs()
    @State private var restored = false
    @State private var window: NSWindow?
    /// Read in the body, so the window follows the session as it changes (another workspace).
    private let dependencies: () -> WideScreenDependencies<DocumentsScreen, SearchScreen, SettingsScreen>
    /// The tabs of this window, kept by the system to restore them at the next launch.
    @SceneStorage("tabs") private var savedTabs = ""
    /// What a window saved when it was a single tab.
    @SceneStorage("tab.place") private var legacyPlace = ""

    public init(dependencies: @escaping () -> WideScreenDependencies<DocumentsScreen, SearchScreen, SettingsScreen>) {
        self.dependencies = dependencies
    }

    public var body: some View {
        // Color.clear: an empty container never appears, and appearing is what restores.
        ZStack {
            Color.clear
            if restored {
                let tab = tabs.active
                MacMainView(tab: tab, tabs: tabs, window: window, dependencies: dependencies)
                    .id(tab.id)
            }
        }
        .focusedSceneValue(\.macTabs, tabs)
        .background {
            WindowAccessor { window in self.window = window }
        }
        .onAppear(perform: restore)
        .onReceive(titles) { title in
            tabs.active.windowTitleChanged(title)
        }
        .onChange(of: tabs.stored(workspaceId: dependencies().workspaceId)) { _, stored in
            if let json = stored?.json { savedTabs = json }
        }
        .onChange(of: window) { _, window in
            for tab in tabs.tabs { tabs.register(tab, window: window) }
        }
        .onDisappear {
            for tab in tabs.tabs { OpenTabs.shared.remove(tab.id) }
        }
    }

    /// The window's title, which SwiftUI sets from the screen of the active tab.
    private var titles: AnyPublisher<String, Never> {
        guard let window else { return Empty().eraseToAnyPublisher() }
        return window.publisher(for: \.title).removeDuplicates().eraseToAnyPublisher()
    }

    private func restore() {
        guard !restored else { return }
        let stored = StoredTabs(json: savedTabs) ?? StoredTabs(legacyJson: legacyPlace)
        if let stored { tabs.restore(stored, workspaceId: dependencies().workspaceId) }
        legacyPlace = ""
        restored = true
        // Every tab goes to its place now, not when first shown, so the strip names them and
        // Claude Code finds their documents.
        let documents = dependencies().documents
        Task {
            for tab in tabs.tabs {
                await tab.applyPendingPlace(documents: documents)
                tabs.register(tab, window: window)
            }
        }
    }
}

#endif
