#if os(macOS)
import AppKit
import GlobalShellFeature
import SwiftUI
import WrDesign
import WrModels
import WrNavigation
import WrPersistenceCore
import WrTheme

/// One tab of a window: its own navigation, kept while other tabs are shown. Only the active
/// tab is drawn; its router, editors count and screen live here so they survive the switch.
@MainActor
@Observable
public final class MacTab: Identifiable {
    public let id = UUID()
    public let router = DocumentsRouter()
    public let openEditors = OpenEditors()
    public var selection: MainDestination = .documents
    /// Grows with every Cmd+F, so the search field takes the cursor (`searchFocusRequest`).
    public var searchFocusRequests = 0
    /// Where the tab goes when it starts: a new tab's place or a restored one's. Nil once applied.
    public internal(set) var pendingPlace: TabPlace?
    /// Opened by Claude Code, maybe while the app is in the background: the tab takes Claude's
    /// side at once instead of waiting to be the active window.
    public var byClaude = false
    /// The title the editor gave the window for a document of this tab, which follows renames;
    /// `id` is that document.
    public internal(set) var documentTitle: (id: String, title: String)?

    private var applyingPlace = false

    public init(place: TabPlace? = nil, byClaude: Bool = false) {
        pendingPlace = place
        self.byClaude = byClaude
    }

    /// Goes to the place the tab was opened or restored on, once.
    public func applyPendingPlace(documents: DocumentsRepository) async {
        guard let place = pendingPlace, !applyingPlace else { return }
        applyingPlace = true
        await router.open(place: place, repository: documents)
        pendingPlace = nil
    }

    /// The name on the tab: what its screen is, the document's title as the editor shows it.
    public var title: String {
        switch selection {
        case .search: return String(localized: "Search")
        case .settings: return String(localized: "Settings")
        case .documents: break
        }
        if let place = pendingPlace, case .document(_, let title) = place {
            return title.isEmpty ? String(localized: "Untitled") : title
        }
        switch router.path.last {
        case .document(let id, let title, _):
            if let shown = documentTitle, shown.id == id, !shown.title.isEmpty { return shown.title }
            return title.isEmpty ? String(localized: "Untitled") : title
        case .folder(let folder): return folder.displayTitle
        case .favorites: return String(localized: "Favorites")
        case .tag(let tag): return tag.name
        case .graph: return String(localized: "Documents graph")
        case nil: return String(localized: "Home")
        }
    }

    /// The symbol on the tab, like the side menu's.
    public var symbol: String {
        switch selection {
        case .search: return "magnifyingglass"
        case .settings: return "gearshape"
        case .documents: break
        }
        switch pendingPlace {
        case .document: return "doc.text"
        case .folder: return "folder"
        case .favorites: return "star"
        case .graph: return "point.3.connected.trianglepath.dotted"
        case nil: break
        }
        switch router.path.last {
        case .document: return "doc.text"
        case .folder, .tag: return "folder"
        case .favorites: return "star"
        case .graph: return "point.3.connected.trianglepath.dotted"
        case nil: return "house"
        }
    }

    /// The window shows `title` while this tab is in front.
    public func windowTitleChanged(_ title: String) {
        guard selection == .documents, let id = router.shownDocumentId else { return }
        documentTitle = (id, title)
    }
}

/// The tabs of one window, like the tabs of a browser or of Notion. Never empty: closing the
/// last tab leaves a new one at the root.
@MainActor
@Observable
public final class MacTabs {
    public private(set) var tabs: [MacTab]
    public private(set) var activeId: UUID

    public init() {
        let first = MacTab()
        tabs = [first]
        activeId = first.id
    }

    public var active: MacTab { tabs.first { $0.id == activeId } ?? tabs[0] }

    public var activeIndex: Int { tabs.firstIndex { $0.id == activeId } ?? 0 }

    /// A new tab right after the active one, shown at once.
    @discardableResult
    public func open(_ place: TabPlace?, byClaude: Bool = false) -> MacTab {
        let tab = MacTab(place: place, byClaude: byClaude)
        tabs.insert(tab, at: min(activeIndex + 1, tabs.count))
        activeId = tab.id
        return tab
    }

    public func activate(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        activeId = id
    }

    /// Closes a tab; the active one gives its place to its right neighbour (else the left one).
    public func close(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        OpenTabs.shared.remove(id)
        tabs.remove(at: index)
        if tabs.isEmpty {
            let root = MacTab()
            tabs = [root]
            activeId = root.id
        } else if id == activeId {
            activeId = tabs[min(index, tabs.count - 1)].id
        }
    }

    /// Moves `id` to where `target` is.
    public func move(_ id: UUID, to target: UUID) {
        guard id != target,
              let from = tabs.firstIndex(where: { $0.id == id }),
              let to = tabs.firstIndex(where: { $0.id == target }) else { return }
        let tab = tabs.remove(at: from)
        tabs.insert(tab, at: to)
    }

    public func showNext() {
        activeId = tabs[(activeIndex + 1) % tabs.count].id
    }

    public func showPrevious() {
        activeId = tabs[(activeIndex - 1 + tabs.count) % tabs.count].id
    }

    /// Tells `OpenTabs` the document `tab` shows (none while search or settings hide it), so
    /// Claude Code finds it even in a tab not drawn since the launch.
    public func register(_ tab: MacTab, window: NSWindow?) {
        let documentId = tab.selection == .documents ? tab.router.shownDocumentId : nil
        OpenTabs.shared.update(tab: tab.id, tabs: self, window: window, documentId: documentId)
    }

    // MARK: - Saving

    /// What the window keeps to restore its tabs at the next launch; nil without a workspace.
    public func stored(workspaceId: String?) -> StoredTabs? {
        guard let workspaceId else { return nil }
        let places = tabs.map { $0.pendingPlace ?? $0.router.place }
        return StoredTabs(workspaceId: workspaceId, places: places, active: activeIndex)
    }

    /// Puts back the tabs saved in this workspace; saved in another one, they mean nothing here.
    public func restore(_ stored: StoredTabs, workspaceId: String?) {
        guard stored.workspaceId == workspaceId, !stored.places.isEmpty else { return }
        tabs = stored.places.map { MacTab(place: $0) }
        activeId = tabs[min(max(stored.active, 0), tabs.count - 1)].id
    }
}

/// The tabs of a window as the scene keeps them. A place is nil at the root.
public struct StoredTabs: Codable, Equatable {
    public let workspaceId: String
    public let places: [TabPlace?]
    public let active: Int

    public init(workspaceId: String, places: [TabPlace?], active: Int) {
        self.workspaceId = workspaceId
        self.places = places
        self.active = active
    }

    public init?(json: String) {
        guard let data = json.data(using: .utf8),
              let stored = try? JSONDecoder().decode(StoredTabs.self, from: data) else { return nil }
        self = stored
    }

    /// The single place a window saved when each tab was a window of its own (before the strip).
    public init?(legacyJson: String) {
        guard let legacy = StoredPlace(json: legacyJson) else { return nil }
        self.init(workspaceId: legacy.workspaceId, places: [legacy.place], active: 0)
    }

    public var json: String? {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }
}

/// The place of a tab as the scene kept it when each tab was a window. Read once to bring those
/// tabs back; nothing writes it any more.
struct StoredPlace: Codable, Equatable {
    let workspaceId: String
    let place: TabPlace?

    init?(json: String) {
        guard let data = json.data(using: .utf8),
              let stored = try? JSONDecoder().decode(StoredPlace.self, from: data) else { return nil }
        self = stored
    }
}

public extension FocusedValues {
    /// The tabs of the window in front, for the menu commands.
    @Entry var macTabs: MacTabs?
}

/// The widest a tab title gets; longer ones end in "…".
private let tabTitleMaxWidth: CGFloat = 220
/// The narrowest a tab gets, so a short title still reads as a tab.
private let tabMinWidth: CGFloat = 110

/// The tabs in the middle of the toolbar, a glass capsule each, like the title capsule the
/// screens show elsewhere, and + for a new one. The row is as wide as its tabs: it grows as
/// tabs are added.
public struct MacToolbarTabs: View {
    let tabs: MacTabs

    public init(tabs: MacTabs) {
        self.tabs = tabs
    }

    public var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(tabs.tabs) { tab in
                    MacTabItem(tab: tab, tabs: tabs)
                }

                Button {
                    tabs.open(nil)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .help("New Tab")
                .accessibilityIdentifier("tabs.new")
            }
        }
    }
}

private struct MacTabItem: View {
    let tab: MacTab
    let tabs: MacTabs
    @State private var isHovered = false

    private var isActive: Bool { tab.id == tabs.activeId }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                tabs.activate(tab.id)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: tab.symbol)
                        .font(.system(size: 12))
                        .foregroundStyle(isActive ? WrTheme.Colors.textSecondary : WrTheme.Colors.textTertiary)

                    Text(tab.title)
                        .fontWeight(isActive ? .semibold : .regular)
                        .foregroundStyle(isActive ? WrTheme.Colors.textSecondary : WrTheme.Colors.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: tabTitleMaxWidth, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isActive ? .isSelected : [])

            // Only on the active tab and under the pointer, like a browser; Cmd+W otherwise.
            if isActive || isHovered {
                Button {
                    tabs.close(tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(WrTheme.Colors.textTertiary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close Tab")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, isActive || isHovered ? 8 : 12)
        .frame(minWidth: tabMinWidth, alignment: .leading)
        .frame(height: 32)
        // Its own width (the toolbar would squeeze it), up to the longest title.
        .fixedSize()
        .glassEffect(isActive ? .regular.interactive() : .clear.interactive(), in: .capsule)
        .contentShape(Capsule())
        .onHover { isHovered = $0 }
        .draggable(tab.id.uuidString)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first.flatMap(UUID.init(uuidString:)) else { return false }
            tabs.move(id, to: tab.id)
            return true
        }
        .contextMenu {
            Button("Close Tab") { tabs.close(tab.id) }
            Button("Close Other Tabs") {
                for other in tabs.tabs where other.id != tab.id { tabs.close(other.id) }
            }
            .disabled(tabs.tabs.count < 2)
        }
    }
}

/// Gives the window a view is in, as soon as the view is put in it (before it shows).
public struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    public init(onWindow: @escaping (NSWindow) -> Void) {
        self.onWindow = onWindow
    }

    public func makeNSView(context: Context) -> NSView {
        WindowReportingView(onWindow: onWindow)
    }

    public func updateNSView(_ nsView: NSView, context: Context) {}

    private final class WindowReportingView: NSView {
        let onWindow: (NSWindow) -> Void

        init(onWindow: @escaping (NSWindow) -> Void) {
            self.onWindow = onWindow
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow(window) }
        }
    }
}

/// The tabs open now, in every window, and the document each one shows, so Claude Code goes to
/// the tab that has a document instead of opening it a second time.
@MainActor
public final class OpenTabs {
    public static let shared = OpenTabs()

    private struct Entry {
        weak var tabs: MacTabs?
        weak var window: NSWindow?
        var documentId: String?
    }

    private var entries: [UUID: Entry] = [:]

    public func update(tab: UUID, tabs: MacTabs, window: NSWindow?, documentId: String?) {
        entries = entries.filter { $0.value.tabs != nil }
        entries[tab] = Entry(tabs: tabs, window: window, documentId: documentId)
    }

    public func remove(_ tab: UUID) {
        entries[tab] = nil
    }

    /// Shows the tab that has `documentId` on screen, if one does (other than `except`).
    /// Returns whether there was one. The tab, once shown, takes Claude's side.
    public func bringToFront(showing documentId: String, except: UUID) -> Bool {
        guard let (id, entry) = entries.first(where: {
            $0.key != except && $0.value.documentId == documentId && $0.value.tabs != nil
        }), let tabs = entry.tabs, tabs.tabs.contains(where: { $0.id == id }) else { return false }

        if let tab = tabs.tabs.first(where: { $0.id == id }) { tab.byClaude = true }
        tabs.activate(id)
        entry.window?.makeKeyAndOrderFront(nil)
        return true
    }
}

/// The tab commands of the File and Window menus, for the window in front.
public struct TabCommands: Commands {
    @FocusedValue(\.macTabs) private var tabs

    public init() {}

    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Tab") { tabs?.open(nil) }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(tabs == nil)
            // Before the system's Close, so Cmd+W closes the tab while there are several; with
            // one tab it is off and Cmd+W closes the window.
            Button("Close Tab") { tabs.map { $0.close($0.activeId) } }
                .keyboardShortcut("w", modifiers: .command)
                .disabled((tabs?.tabs.count ?? 0) < 2)
        }
        CommandGroup(before: .windowList) {
            Button("Show Previous Tab") { tabs?.showPrevious() }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled((tabs?.tabs.count ?? 0) < 2)
            Button("Show Next Tab") { tabs?.showNext() }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled((tabs?.tabs.count ?? 0) < 2)
            Divider()
        }
    }
}

public enum MainWindow {
    public static let id = "main"
}
#endif
