import DocumentsFeature
import SwiftUI
import WrDocuments
import WrDesign
import WrLocalPresentations
import WrModels
import WrNavigation
import WrPersistenceCore
import WrTheme

/// Where the side menu of landscape can go: the tabs of the tab bar it replaces.
public enum MainDestination: Hashable {
    case documents
    case search
    case settings
}

/// What the side menu and the folder tree need from the app, built by `AppContainer` for the
/// open space and workspace.
public struct GlobalShellDependencies {
    /// Shown at the top of the menu; nil shows "Documents".
    public let workspaceName: String?
    public let documents: DocumentsRepository
    /// Shows the spinner by "Folders" while a folder loads from the backend.
    public let contentLoad: ContentLoadActivity
    /// The presentations of the workspace, shown in their folders.
    public let presentations: () -> [WebPresentation]
    /// Where to open one of them: its public link, or a temporary one while it is private.
    public let presentationLink: (WebPresentation) async throws -> String
    /// The presentations made on this Mac; nil where there is no local AI.
    public let localPresentations: LocalPresentations?

    public init(
        workspaceName: String?,
        documents: DocumentsRepository,
        contentLoad: ContentLoadActivity,
        presentations: @escaping () -> [WebPresentation],
        presentationLink: @escaping (WebPresentation) async throws -> String = { $0.url },
        localPresentations: LocalPresentations? = nil
    ) {
        self.workspaceName = workspaceName
        self.documents = documents
        self.contentLoad = contentLoad
        self.presentations = presentations
        self.presentationLink = presentationLink
        self.localPresentations = localPresentations
    }
}

/// Menu on the left in landscape, in place of the tab bar, like `SideGlobalMenu` of the Compose
/// app: the main destinations, then the folder tree of the workspace.
public struct SideGlobalMenu: View {
    @Binding private var selection: MainDestination
    private let router: DocumentsRouter
    private let fixedWidth: Bool
    private let dependencies: GlobalShellDependencies

    /// `fixedWidth` keeps the menu at the width of the landscape layout; the Mac sidebar column
    /// sizes it instead.
    public init(
        selection: Binding<MainDestination>,
        router: DocumentsRouter,
        dependencies: GlobalShellDependencies,
        fixedWidth: Bool = true
    ) {
        _selection = selection
        self.router = router
        self.dependencies = dependencies
        self.fixedWidth = fixedWidth
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text(dependencies.workspaceName ?? String(localized: "Documents"))
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)

                destinationRow(.search, title: "Search", systemImage: "magnifyingglass")
                destinationRow(.documents, title: "Home", systemImage: "house")
                favoritesRow
                graphRow
                destinationRow(.settings, title: "Settings", systemImage: "gearshape")

                SidebarFolders(router: router, dependencies: dependencies) { selection = .documents }
                    .padding(.top, 20)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
        }
        .frame(width: fixedWidth ? 234 : nil)
        .frame(maxWidth: fixedWidth ? nil : .infinity)
        .background(WrTheme.Colors.bgSidebar.ignoresSafeArea())
    }

    private func destinationRow(_ destination: MainDestination, title: LocalizedStringKey, systemImage: String) -> some View {
        // Home and Favorites share the Documents tab; only one of them is highlighted.
        let isSelected = selection == destination && !(destination == .documents && showsFavorites)
        return Button {
            if destination == .documents, selection == .documents {
                router.reset()
            }
            selection = destination
        } label: {
            Label(title, systemImage: systemImage)
                .font(.body.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? WrTheme.Colors.accent : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(isSelected ? WrTheme.Colors.accent.opacity(0.12) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("sideMenu.\(destination)")
    }

    /// Every favorite of the workspace, like "Favorites" of the Compose side menu.
    private var favoritesRow: some View {
        let isSelected = selection == .documents && showsFavorites
        return Button {
            selection = .documents
            router.openFavorites()
        } label: {
            Label("Favorites", systemImage: "star")
                .font(.body.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? WrTheme.Colors.accent : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(isSelected ? WrTheme.Colors.accent.opacity(0.12) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("sideMenu.favorites")
    }

    /// The force graph of the workspace, like the graph of the Compose desktop app.
    private var graphRow: some View {
        Button {
            selection = .documents
            router.openGraph()
        } label: {
            Label("Documents graph", systemImage: "point.3.connected.trianglepath.dotted")
                .font(.body)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .frame(height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sideMenu.graph")
    }

    private var showsFavorites: Bool { router.showsFavorites }
}

/// The folder tree of the workspace for a side menu: a "Folders" header with a button for a new
/// folder, then the tree from the root, with the folders expanding in place. `onOpen` runs when
/// a folder or a document is picked, so the menu can show the documents.
public struct SidebarFolders: View {
    @Environment(\.openURL) private var openURL
    private let router: DocumentsRouter
    private let onOpen: () -> Void
    private let dependencies: GlobalShellDependencies
    @State private var newFolderTitle = ""
    @State private var presentationError: String?
    @State private var asksNewFolderTitle = false

    public init(router: DocumentsRouter, dependencies: GlobalShellDependencies, onOpen: @escaping () -> Void) {
        self.router = router
        self.dependencies = dependencies
        self.onOpen = onOpen
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Folders")
                    .font(SideMenuStyle.sectionFont)
                    .foregroundStyle(.secondary)
                    .textCase(SideMenuStyle.sectionCase)
                // Shows while a document opens or a folder expands, from the device and then the backend.
                if dependencies.contentLoad.isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .padding(.leading, 6)
                        .accessibilityLabel("Loading document")
                        .accessibilityIdentifier("sideMenu.loadingDocument")
                }
                Spacer()
                Button {
                    newFolderTitle = ""
                    asksNewFolderTitle = true
                } label: {
                    Image(systemName: "plus")
                        .font(.caption.weight(.bold))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New folder")
                .accessibilityIdentifier("sideMenu.newFolder")
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)

            FolderTreeLevel(parentId: Folder.rootId, depth: 0, router: router, dependencies: dependencies, open: open)
                .padding(.leading, SideMenuStyle.treeInset)
        }
        .alert(
            "Could not open the presentation",
            isPresented: Binding(get: { presentationError != nil }, set: { if !$0 { presentationError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(presentationError ?? "")
        }
        .alert("New folder", isPresented: $asksNewFolderTitle) {
            TextField("Title", text: $newFolderTitle)
            Button("Cancel", role: .cancel) {}
            Button("Create") { createFolder() }
        }
    }

    private func open(_ item: FolderItem) {
        onOpen()
        switch item {
        case .folder(let folder):
            Task { await router.open(folder: folder, repository: dependencies.documents) }
        case .document(let document):
            router.open(document: document)
        case .presentation(let presentation):
            open(presentation)
        case .localPresentation(let presentation, _):
            open(presentation)
        }
    }

    private func open(_ presentation: LocalPresentation) {
        #if os(macOS)
        Task {
            do {
                if let url = try await dependencies.localPresentations?.url(for: presentation.id) { openURL(url) }
            } catch {
                presentationError = error.localizedDescription
            }
        }
        #endif
    }

    private func open(_ presentation: WebPresentation) {
        Task {
            do {
                if let url = URL(string: try await dependencies.presentationLink(presentation)) { openURL(url) }
            } catch {
                presentationError = error.localizedDescription
            }
        }
    }

    private func createFolder() {
        let title = newFolderTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            _ = try? await dependencies.documents.createFolder(
                title: title.isEmpty ? String(localized: "Untitled") : title,
                parentId: Folder.rootId
            )
            router.contentsChanged()
        }
    }
}

/// The look of the rows of the tree. On the iPad the tree sits under the rows of the system
/// sidebar, so its rows match them; the Mac sidebar and the side menu are denser.
private enum SideMenuStyle {
    #if os(macOS)
    static let rowFont: Font = .subheadline
    static let rowHeight: CGFloat = 32
    static let sectionFont: Font = .caption.weight(.semibold)
    static let sectionCase: Text.Case? = .uppercase
    static let treeInset: CGFloat = 0
    #else
    static let rowFont: Font = .body
    static let rowHeight: CGFloat = 44
    static let sectionFont: Font = .body
    static let sectionCase: Text.Case? = nil
    /// The column of the chevrons goes in the margin of the sidebar, so the icons of the tree
    /// line up with the icons of the rows above it.
    static let treeInset: CGFloat = -24
    #endif
}

/// The folders and documents inside `parentId`; folders expand in place.
private struct FolderTreeLevel: View {
    let parentId: String
    let depth: Int
    let router: DocumentsRouter
    let dependencies: GlobalShellDependencies
    let open: (FolderItem) -> Void
    /// Set on the Mac, where each window is a tab: Cmd+click and the right-click menu use it.
    @Environment(\.openInNewTab) private var openInNewTab
    @State private var contents = FolderContents()
    /// The presentations of this folder.
    @State private var presentations: [WebPresentation] = []
    /// Folders of the presentations made on this Mac that were deleted.
    @State private var missingFolders: Set<String> = []
    @State private var expanded: Set<String> = []
    /// Counts the loads of this level: only the latest one may show what it read.
    @State private var loadGeneration = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(sortedFolders) { folder in
                row(
                    title: folder.displayTitle,
                    icon: { FolderIconImage(icon: folder.icon) },
                    iconButton: {
                        FolderIconButton(icon: folder.icon) { icon in changeIcon(ofFolder: folder.id, to: icon) }
                            .frame(width: 20, height: SideMenuStyle.rowHeight)
                    },
                    isExpanded: expanded.contains(folder.id),
                    toggle: { toggle(folder.id) }
                ) { open(.folder(folder)) }
                .openInNewTab(.folder(folder), openInNewTab)

                if expanded.contains(folder.id) {
                    FolderTreeLevel(parentId: folder.id, depth: depth + 1, router: router, dependencies: dependencies, open: open)
                }
            }
            ForEach(sortedDocuments) { document in
                row(
                    title: document.displayTitle,
                    icon: { DocumentIconImage(icon: document.icon, defaultColor: .secondary) },
                    iconButton: {
                        DocumentIconButton(icon: document.icon) { icon in changeIcon(of: document.id, to: icon) }
                    }
                ) {
                    open(.document(document))
                }
                .openInNewTab(.document(document), openInNewTab)
            }
            ForEach(presentations) { presentation in
                row(
                    title: presentation.title,
                    icon: { Image(systemName: "play.rectangle") }
                ) {
                    open(.presentation(presentation))
                }
            }
            ForEach(localPresentations) { presentation in
                row(
                    title: presentation.title,
                    icon: { Image(systemName: "play.rectangle") }
                ) {
                    open(.localPresentation(presentation, isBeingWritten: false))
                }
            }
        }
        .task(id: router.treeVersion) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .webPresentationsChanged)) { _ in
            Task { await loadLocal() }
        }
    }

    /// The ones made on this Mac, once there is something to open.
    private var localPresentations: [LocalPresentation] {
        (dependencies.localPresentations?.presentations(inFolder: parentId, missing: missingFolders) ?? [])
            .filter { $0.deck != nil }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private func folderExists(_ id: String) async -> Bool {
        (try? await dependencies.documents.folder(id: id)).flatMap { $0 }.map { !$0.deleted } ?? false
    }

    private var sortedFolders: [Folder] {
        contents.folders.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private var sortedDocuments: [WrDocument] {
        contents.documents.sorted { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
    }

    private func toggle(_ id: String) {
        withAnimation(.snappy) {
            if expanded.contains(id) {
                expanded.remove(id)
            } else {
                expanded.insert(id)
            }
        }
    }

    private func row<Icon: View>(
        title: String,
        @ViewBuilder icon: () -> Icon,
        isExpanded: Bool? = nil,
        toggle: @escaping () -> Void = {},
        action: @escaping () -> Void
    ) -> some View {
        row(title: title, icon: icon, iconButton: { EmptyView() }, hasIconButton: false, isExpanded: isExpanded, toggle: toggle, action: action)
    }

    /// A row whose icon is a button of its own (the icon picker of a document): it sits before
    /// the title, outside the button that opens the row, so a click on it doesn't open the row.
    private func row<Icon: View, IconButton: View>(
        title: String,
        @ViewBuilder icon: () -> Icon,
        @ViewBuilder iconButton: () -> IconButton,
        hasIconButton: Bool = true,
        isExpanded: Bool? = nil,
        toggle: @escaping () -> Void = {},
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 4) {
            // Expands a folder; documents keep the space so titles line up.
            Button(action: toggle) {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded == true ? 90 : 0))
                    .frame(width: 20, height: SideMenuStyle.rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isExpanded == nil ? 0 : 1)
            .disabled(isExpanded == nil)
            .accessibilityLabel(isExpanded == true ? "Collapse" : "Expand")

            if hasIconButton {
                iconButton()
                    .font(SideMenuStyle.rowFont)

                Button(action: action) {
                    Text(title.isEmpty ? String(localized: "Untitled") : title)
                        .lineLimit(1)
                        .foregroundStyle(WrTheme.Colors.textSecondary)
                        .font(SideMenuStyle.rowFont)
                        .frame(maxWidth: .infinity, minHeight: SideMenuStyle.rowHeight, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Button(action: action) {
                    Label {
                        Text(title.isEmpty ? String(localized: "Untitled") : title)
                            .lineLimit(1)
                            .foregroundStyle(WrTheme.Colors.textSecondary)
                    } icon: {
                        icon()
                            .foregroundStyle(.secondary)
                    }
                    .font(SideMenuStyle.rowFont)
                    .frame(maxWidth: .infinity, minHeight: SideMenuStyle.rowHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, CGFloat(depth) * 14 + 4)
    }

    /// Shows what is on the device right away, then fetches the children from the backend: a
    /// folder received inside its parent has its contents on the backend only until it is
    /// opened somewhere. The root is synced by the Home screen already.
    private func load() async {
        await loadLocal()
        guard depth > 0, let syncing = dependencies.documents as? DocumentSyncing else { return }
        await dependencies.contentLoad.track {
            // Offline or the backend failed: what's on the device is still shown.
            guard (try? await syncing.syncFolder(parentId)) != nil else { return }
            await loadLocal()
        }
    }

    private func loadLocal() async {
        loadGeneration += 1
        let generation = loadGeneration
        guard let loaded = try? await dependencies.documents.folderContents(folderId: parentId) else { return }
        let found = await FolderPresentations.of(
            folderId: parentId,
            in: dependencies.presentations(),
            folderExists: folderExists
        )
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        let missing = parentId == Folder.rootId ? await dependencies.localPresentations?.missingFolders(exists: folderExists) ?? [] : []
        // A newer load started meanwhile: its result is the one to show.
        guard generation == loadGeneration else { return }
        contents = loaded
        presentations = found
        missingFolders = missing
    }

    /// Shown here right away; the list of the folder reloads to show it on the card too.
    private func changeIcon(ofFolder folderId: String, to icon: IconInfo?) {
        guard let index = contents.folders.firstIndex(where: { $0.id == folderId }) else { return }
        // A load already on its way read the old icon: its result is dropped.
        loadGeneration += 1
        contents.folders[index].icon = icon
        let folder = contents.folders[index]
        Task {
            _ = try? await dependencies.documents.updateFolder(folder)
            router.contentsChanged()
        }
    }

    /// Shown here right away; the list of the folder reloads to show it on the card too.
    private func changeIcon(of documentId: String, to icon: IconInfo?) {
        if let index = contents.documents.firstIndex(where: { $0.id == documentId }) {
            // A load already on its way read the old icon: its result is dropped.
            loadGeneration += 1
            contents.documents[index].icon = icon
        }
        Task {
            try? await dependencies.documents.updateDocumentIcon(id: documentId, icon: icon)
            router.contentsChanged()
        }
    }
}

private extension View {
    /// Cmd+click and the right-click menu open the item in a new tab, where there are tabs.
    func openInNewTab(_ item: FolderItem, _ openInNewTab: ((TabPlace) -> Void)?) -> some View {
        let open = item.tabPlace.flatMap { place in openInNewTab.map { open in { open(place) } } }
        return openInNewTabOnCommandClick(open)
            .itemContextMenu(item, openInNewTab: open)
    }
}
