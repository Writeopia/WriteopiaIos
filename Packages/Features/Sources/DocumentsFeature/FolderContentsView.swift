import EditorFeature
import PresentationAssistantFeature
import PresentationsFeature
import SwiftUI
import WrAI
import WrDesign
import WrLocalPresentations
import WrModels
import WrNavigation
import WrPersistenceCore
import WrPresentations
import WrTheme

struct FolderContentsView: View {
    @State private var viewModel: FolderContentsViewModel
    /// The presentation to delete, waiting for a confirmation.
    @State private var deletingPresentation: WebPresentation?
    /// Who can open a presentation ("Share" in the menu of its card).
    @State private var sharingPresentation: ShareViewModel?
    /// The presentation whose texts are being edited ("Edit" in the menu of its card).
    @State private var editingPresentation: WebPresentation?
    /// Edits the texts of the presentations; nil outside an online workspace.
    private let presentationEditor: WebPresentationEditing?
    /// The AI work running in the background, for the indicator of the toolbar.
    private let aiTasks: AiTasks
    /// The "+ → Presentation" assistant; nil outside an online workspace.
    private let presentationAssistant: PresentationAssistantDependencies?
    /// "+ → Presentation on this Mac"; nil where there is no local AI (iOS).
    private let localPresentations: LocalPresentations?
    private let localPresentationsAi: (any StructuredGenerating)?
    /// The sheet of the presentations made on this Mac, and what it opens on.
    @State private var localPresentationsPlace: LocalPresentationsPlace?
    @State private var deletingLocalPresentation: LocalPresentation?
    /// The presentation assistant open over the folder.
    @State private var openAssistant: PresentationAssistantViewModel?
    @Environment(\.openURL) private var openURL
    @Binding private var path: [DocumentsRoute]
    /// Set on the Mac, where each window is a tab: Cmd+click and the right-click menu use it.
    @Environment(\.openInNewTab) private var openInNewTab
    @Environment(\.toolbarTabs) private var toolbarTabs
    /// New folders use `FolderEditSheet`, to pick an icon; new documents open right away.
    @State private var showsNewFolder = false
    @State private var showsMoveSelection = false
    /// Folder currently under a drag, highlighted as the drop target.
    @State private var dropTargetId: String?
    @State private var movedCount = 0
    @State private var swipeSelection = SwipeSelectionCoordinator()
    @State private var dragSelection = DragSelection()
    @State private var folderSheet: FolderSheet?
    @State private var confirmsFolderDeletion = false
    /// A folder of the list being edited from the "more" button of its card, or from its
    /// context menu on the Mac.
    @State private var editingFolder: Folder?
    private let title: String
    private let rootTitle: String
    private let contentsVersion: Int
    private let onItemsChange: () -> Void
    /// Namespace of the zoom into the editor; nil where the cards don't push the editor.
    private let transitionNamespace: Namespace.ID?

    private static var minCardWidth: CGFloat { CardSize.minWidth }

    private static let gridSpacing: CGFloat = 12
    private let columns = [GridItem(.adaptive(minimum: FolderContentsView.minCardWidth), spacing: FolderContentsView.gridSpacing)]
    @State private var contentWidth: CGFloat = 0
    /// How deep in the navigation stack this folder is, to notice when it is on top again.
    @State private var depth: Int?

    init(
        folderId: String,
        folder: Folder? = nil,
        tag: DocumentTag? = nil,
        title: String,
        rootTitle: String,
        repository: DocumentsRepository,
        aiClient: AiStreaming? = nil,
        settings: FolderDisplaySettings,
        path: Binding<[DocumentsRoute]>,
        contentsVersion: Int = 0,
        onItemsChange: @escaping () -> Void = {},
        transitionNamespace: Namespace.ID? = nil,
        presentations: WebPresentationsRepository? = nil,
        presentationEditor: WebPresentationEditing? = nil,
        aiTasks: AiTasks = AiTasks(),
        presentationAssistant: PresentationAssistantDependencies? = nil,
        localPresentations: LocalPresentations? = nil,
        localPresentationsAi: (any StructuredGenerating)? = nil
    ) {
        self.presentationEditor = presentationEditor
        self.presentationAssistant = presentationAssistant
        self.localPresentations = localPresentations
        self.localPresentationsAi = localPresentationsAi
        self.aiTasks = aiTasks
        _viewModel = State(
            initialValue: FolderContentsViewModel(
                folderId: folderId, folder: folder, tag: tag, repository: repository, aiClient: aiClient, settings: settings,
                presentations: presentations, localPresentations: localPresentations, aiTasks: aiTasks
            )
        )
        _path = path
        self.title = title
        self.rootTitle = rootTitle
        self.contentsVersion = contentsVersion
        self.onItemsChange = onItemsChange
        self.transitionNamespace = transitionNamespace
    }

    private var settings: FolderDisplaySettings { viewModel.settings }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let tag = viewModel.tag {
                        TagHeaderView(tag: tag)
                    }
                    // Inside the scroll view, not in a top inset: an inset hides the large title on iOS 26+.
                    if !viewModel.isRoot, !viewModel.isTag {
                        FolderBreadcrumb(
                            rootTitle: rootTitle,
                            ancestors: viewModel.ancestors,
                            current: viewModel.folder?.displayTitle ?? title,
                            onSelect: navigate(toAncestor:)
                        )
                    }
                    arrangedItems
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
                        .padding([.horizontal, .bottom])
                        .padding(.top, viewModel.isRoot ? 16 : 4)
                        .background { SwipeSelectionInstaller(coordinator: swipeSelection) }
                        .environment(\.swipeSelection, swipeSelection)
                }
                // The content fills the visible height, so a drag can start anywhere on the
                // empty space and select the items it crosses, like the Compose app.
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .top)
                .contentShape(Rectangle())
                .dragSelectionBox(dragSelection)
                // Image files dropped from the Finder become notes, like the Compose app.
                .dropDestination(for: URL.self) { urls, _ in
                    let images = urls.filter { ImageProcessing.supportedExtensions.contains($0.pathExtension.lowercased()) }
                    guard !images.isEmpty else { return false }
                    Task { await viewModel.importImages(images) }
                    return true
                }
                .onAppear {
                    dragSelection.onChange = { [viewModel] id, isInside in viewModel.select(id, isInside) }
                    swipeSelection.onScrollViewFound = { [dragSelection] scrollView in dragSelection.scrollView = scrollView }
                    if let scrollView = swipeSelection.scrollView { dragSelection.scrollView = scrollView }
                }
            }
        }
        // On the scroll view only: applied to the whole screen, the sheets would inherit it and
        // get a pull to refresh of their own.
        .refreshable { await viewModel.load() }
        // Kept in a modifier of its own: one chain this long is more than the CI's Xcode type-checks in time.
        .modifier(presentationSheets)
        .background(WrTheme.Colors.bgApp)
        .modifier(folderMenuPresentations)
        // A folder of the list, edited from the "more" button of its card, like the edition
        // dialog of a folder card in the Compose app.
        .sheet(item: $editingFolder) { folder in
            FolderEditSheet(folder: folder) { title, icon in
                Task {
                    if await viewModel.updateFolder(id: folder.id, title: title, icon: icon) { onItemsChange() }
                }
            }
            .presentationDetents([.medium, .large])
            .wrSheetSize(width: 440, height: 440)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .animation(.snappy, value: viewModel.hasSelection)
        .animation(.snappy, value: viewModel.isSummarizing)
        .animation(.snappy, value: viewModel.lastDrop)
        .alert(
            "Could not summarize",
            isPresented: Binding(get: { viewModel.summaryError != nil }, set: { if !$0 { viewModel.summaryError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.summaryError ?? "")
        }
        .animation(.snappy, value: viewModel.items.map(\.id))
        // Keeps the folder tree of the side menu in step.
        .onChange(of: viewModel.items.map(\.id)) { onItemsChange() }
        .animation(.snappy, value: settings.arrangement)
        .animation(.snappy, value: dropTargetId)
        .sensoryFeedback(.success, trigger: movedCount)
        .overlay {
            WrStateOverlay(
                isLoading: viewModel.isLoading,
                isEmpty: viewModel.isEmpty,
                errorMessage: viewModel.errorMessage,
                emptyTitle: viewModel.isTag ? "No documents carry this tag yet." : "This folder is empty",
                emptyImage: viewModel.isTag ? "tag" : "folder",
                retry: { Task { await viewModel.load() } }
            )
        }
        .navigationTitle(viewModel.folder?.displayTitle ?? title)
        // A large title can't show an icon, so inside a folder the title is inline, with the icon.
        .toolbarTitleDisplayMode(viewModel.isRoot ? .automatic : .inline)
        .toolbar { toolbarItems }
        .task {
            depth = path.count
            await viewModel.load()
        }
        // Back from a document or a subfolder: show what changed there (the edited preview, the
        // sync state). On macOS the task above doesn't run again when the stack pops.
        .onChange(of: path.count) { previous, current in
            guard let depth, previous > depth, current == depth else { return }
            Task { await viewModel.load() }
        }
        // Something outside the list, like the side menu, changed the folders.
        .onChange(of: contentsVersion) { Task { await viewModel.loadLocal() } }
        .sheet(isPresented: $showsMoveSelection) {
            FolderPickerSheet(
                excludedFolderIds: viewModel.selectedFolderIds,
                currentParentId: viewModel.folderId,
                rootTitle: rootTitle,
                repository: viewModel.repository
            ) { folderId in
                Task { await viewModel.moveSelected(to: folderId) }
            }
            .wrSheetSize(width: 440, height: 520)
        }
        .modifier(PresentationAssistantHost(viewModel: $openAssistant))
        .modifier(localPresentationSheets)
        .sheet(isPresented: $showsNewFolder) {
            FolderEditSheet(folder: nil) { title, icon in
                Task { await viewModel.createFolder(title: title, icon: icon) }
            }
            .presentationDetents([.medium, .large])
            .wrSheetSize(width: 440, height: 440)
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { viewModel.actionError != nil },
                set: { if !$0 { viewModel.actionError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.actionError ?? "")
        }
    }

    /// The title of a folder, the graph, the folder menu, the sync state and the add menu.
    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        if let toolbarTabs {
            ToolbarTabsItem(toolbarTabs)
        } else if !viewModel.isRoot, !viewModel.isFavorites, !viewModel.isTag {
            ToolbarItem(placement: .principal) {
                folderTitle
            }
        }
        if viewModel.isRoot {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    path.append(DocumentsRoute.graph)
                } label: {
                    Label("Documents graph", systemImage: "point.3.connected.trianglepath.dotted")
                }
                .accessibilityIdentifier("documents.graph")
            }
        }
        if !viewModel.isTag {
            ToolbarItem(placement: .primaryAction) {
                folderMenu
            }
        }
        ToolbarItem(placement: .wrTrailing) {
            AiTasksIndicator(tasks: aiTasks)
        }
        ToolbarItem(placement: .wrTrailing) {
            if viewModel.isSyncing {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Syncing")
            }
        }
        if viewModel.canCreateItems {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        createDocument()
                    } label: {
                        Label("New document", systemImage: "doc.badge.plus")
                    }
                    Button {
                        showsNewFolder = true
                    } label: {
                        Label("New folder", systemImage: "folder.badge.plus")
                    }
                    if let presentationAssistant {
                        Button {
                            openAssistant = presentationAssistant.viewModel(folderId: viewModel.folderId)
                        } label: {
                            Label("Presentation", systemImage: "rectangle.on.rectangle.angled")
                        }
                        .accessibilityIdentifier("documents.add.presentation")
                    }
                    if localPresentations != nil {
                        Button {
                            localPresentationsPlace = .new
                        } label: {
                            Label("Presentation on this Mac", systemImage: "desktopcomputer")
                        }
                        .accessibilityIdentifier("documents.add.localPresentation")
                    }
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .accessibilityIdentifier("documents.add")
            }
        }
    }

    /// The bar at the bottom: the selection menu, the summary in progress or the undo of a drop.
    @ViewBuilder
    private var bottomBar: some View {
        if viewModel.hasSelection {
            DocumentsSelectionMenu(
                count: viewModel.selectedIds.count,
                isFavorite: viewModel.selectionIsFavorite,
                showsCopy: !viewModel.selectionHasFolders,
                showsSummary: viewModel.canSummarize && !viewModel.selectionHasFolders,
                showsIndex: !viewModel.selectionHasFolders,
                onCopy: { Task { await viewModel.copySelected() } },
                onFavorite: { Task { await viewModel.favoriteSelected() } },
                onSummary: { viewModel.summarizeSelected() },
                onIndex: { withAnimation(.snappy) { viewModel.indexSelected() } },
                onMove: { showsMoveSelection = true },
                onDelete: { Task { await viewModel.deleteSelected() } },
                onClose: { withAnimation(.snappy) { viewModel.clearSelection() } }
            )
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if viewModel.isSummarizing {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Label("Summarizing…", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                Button {
                    withAnimation(.snappy) { viewModel.cancelSummary() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Cancel summary")
                .accessibilityLabel("Cancel summary")
                .accessibilityIdentifier("documents.summary.cancel")
            }
            .padding(.leading, 16)
            .padding(.trailing, 6)
            .frame(height: 44)
            .background(.regularMaterial, in: Capsule())
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let drop = viewModel.lastDrop {
            DropUndoBanner(
                drop: drop,
                onUndo: { Task { await viewModel.undo(drop) } },
                onTimeout: { withAnimation(.snappy) { viewModel.dismiss(drop) } }
            )
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: - Layouts

    /// The items as a list, a grid or a staggered grid, like the arrangements of the Compose app.
    @ViewBuilder
    private var arrangedItems: some View {
        switch settings.arrangement {
        case .list:
            // Folders and documents in sections of their own, each in the order chosen.
            LazyVStack(alignment: .leading, spacing: 8) {
                listSection("Folders", items: viewModel.items.filter(\.isFolder))
                listSection("Documents", items: viewModel.items.filter { !$0.isFolder && !$0.isPresentation })
                listSection("Presentations", items: viewModel.items.filter(\.isPresentation))
            }
        case .grid:
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(viewModel.items) { cell($0, style: .grid) }
            }
        case .staggeredGrid:
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(staggeredColumns.enumerated()), id: \.offset) { _, column in
                    LazyVStack(spacing: 12) {
                        ForEach(column) { cell($0, style: .staggered) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func listSection(_ title: LocalizedStringKey, items: [FolderItem]) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { cell($0, style: .row) }
            } header: {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(WrTheme.Colors.textTertiary)
                    .textCase(.uppercase)
                    .padding(.horizontal, 4)
                    .padding(.top, 8)
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }

    /// Items spread over the columns of the staggered grid, each going to the shortest column so
    /// they stay balanced.
    private var staggeredColumns: [[FolderItem]] {
        // As many columns as cards of the minimum width fit, at least two.
        let fitting = Int((contentWidth + Self.gridSpacing) / (Self.minCardWidth + Self.gridSpacing))
        let count = max(2, fitting)
        var columns = Array(repeating: [FolderItem](), count: count)
        var heights = Array(repeating: 0, count: count)
        for item in viewModel.items {
            let shortest = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            columns[shortest].append(item)
            heights[shortest] += item.estimatedStaggeredHeight
        }
        return columns
    }

    private func cell(_ item: FolderItem, style: ItemCard.Style) -> some View {
        opener(of: item) {
            ItemCard(
                item: item,
                isDropTarget: dropTargetId == item.id,
                isSelected: viewModel.isSelected(item.id),
                style: style,
                showsSyncState: viewModel.showsSyncState,
                onFolderIconPick: item.isFolder ? { icon in changeIcon(of: item.id, to: icon) } : nil,
                onFolderEdit: folderOf(item).map { folder in { editingFolder = folder } },
                presentationActions: presentationActions,
                localPresentationActions: localPresentationActions
            )
        }
        .buttonStyle(.plain)
        .openInNewTabOnCommandClick(item.tabPlace.flatMap { place in openInNewTab.map { open in { open(place) } } })
        .itemContextMenu(
            item,
            openInNewTab: item.tabPlace.flatMap { place in openInNewTab.map { open in { open(place) } } },
            onEdit: { folder in editingFolder = folder },
            onCreateIndex: { folder in viewModel.indexFolder(folder) }
        )
        .presentationContextMenu(item, actions: presentationActions, localActions: localPresentationActions)
        .zoomTransitionSource(id: item.id, in: transitionNamespace, enabled: !item.isFolder)
        // Slide a card sideways to select it, like the Compose notes list.
        .slideToSelect { viewModel.toggleSelection(item.id) }
        .selectableByDrag(id: item.id)
        .accessibilityAction(named: viewModel.isSelected(item.id) ? "Unselect" : "Select") {
            viewModel.toggleSelection(item.id)
        }
        .draggable(item.payload.rawValue) {
            ItemCard(item: item, isDropTarget: false, isSelected: false)
                .frame(width: 160)
        }
        .folderDropDestination(item) { payload, folder in
            Task {
                if await viewModel.move(payload, into: folder) {
                    movedCount += 1
                }
            }
        } isTargeted: { targeted in
            if targeted {
                dropTargetId = item.id
            } else if dropTargetId == item.id {
                dropTargetId = nil
            }
        }
    }

    /// The icon and the name of the folder shown, in the navigation bar.
    private var folderTitle: some View {
        HStack(spacing: 6) {
            FolderIconButton(icon: viewModel.folder?.icon) { icon in
                Task {
                    // The icon shows in the side menu tree too.
                    if await viewModel.changeIcon(icon) { onItemsChange() }
                }
            }
            Text(viewModel.folder?.displayTitle ?? title)
                .fontWeight(.semibold)
                .lineLimit(1)
        }
        #if os(macOS)
        // The toolbar of macOS draws a capsule around the item, tight on its content.
        .padding(.horizontal, 10)
        #endif
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("documents.folderTitle")
    }

    // MARK: - Edition menu of the folder

    /// Opens the bottom sheet with how the folder is shown and sorted and, inside a folder,
    /// editing, moving and deleting it, like the edition menu of the Compose notes list.
    private var folderMenu: some View {
        Button {
            folderSheet = .options
        } label: {
            Label("Folder options", systemImage: "ellipsis.circle")
        }
        .accessibilityIdentifier("documents.folderMenu")
    }

    /// A folder or a document pushes its screen; a presentation opens in the browser
    /// (or is selected, while selecting).
    @ViewBuilder
    private func opener<Label: View>(of item: FolderItem, @ViewBuilder label: () -> Label) -> some View {
        if case .presentation(let presentation) = item {
            Button {
                if viewModel.hasSelection {
                    viewModel.toggleSelection(presentation.id)
                } else {
                    openPresentation(presentation)
                }
            } label: {
                label()
            }
        } else if case .localPresentation(let presentation, _) = item {
            Button {
                if viewModel.hasSelection {
                    viewModel.toggleSelection(presentation.id)
                } else {
                    openLocalPresentation(presentation)
                }
            } label: {
                label()
            }
        } else if let route = item.route {
            NavigationLink(value: route) { label() }
        }
    }

    /// Sharing, deleting and editing the presentations, outside of `body` so it type-checks in time.
    private var presentationSheets: PresentationChanges {
        PresentationChanges(
            viewModel: viewModel,
            deleting: $deletingPresentation,
            sharing: $sharingPresentation,
            editing: $editingPresentation,
            editor: presentationEditor,
            aiTasks: aiTasks
        )
    }

    /// The actions of the presentation cards of this folder.
    private var presentationActions: PresentationActions {
        PresentationActions(
            open: openPresentation,
            edit: presentationEditor.map { _ in { presentation in editingPresentation = presentation } },
            share: { sharingPresentation = viewModel.sharing($0) },
            delete: { deletingPresentation = $0 }
        )
    }

    private func openPresentation(_ presentation: WebPresentation) {
        Task {
            if let url = await viewModel.link(for: presentation) { openURL(url) }
        }
    }

    private var localPresentationSheets: LocalPresentationsHost {
        LocalPresentationsHost(
            place: $localPresentationsPlace,
            deleting: $deletingLocalPresentation,
            library: localPresentations,
            ai: localPresentationsAi,
            folderId: viewModel.folderId,
            onDelete: { viewModel.deleteLocalPresentations(ids: [$0]) }
        )
    }

    /// The actions of the cards of the presentations made on this Mac.
    private var localPresentationActions: LocalPresentationActions {
        LocalPresentationActions(
            open: openLocalPresentation,
            edit: { localPresentationsPlace = .editing($0.id) },
            resume: localPresentationsAi.map { ai in
                { presentation in
                    localPresentations?.resume(presentation.id, ai: ai) { openURL($0) }
                }
            },
            export: { viewModel.exportLocalPresentation($0) },
            delete: { deletingLocalPresentation = $0 }
        )
    }

    /// In the browser, or how it goes while there is nothing to show yet.
    private func openLocalPresentation(_ presentation: LocalPresentation) {
        guard presentation.deck != nil else {
            localPresentationsPlace = .waiting(presentation.id)
            return
        }
        Task {
            if let url = await viewModel.link(for: presentation) { openURL(url) }
        }
    }

    private func folderOf(_ item: FolderItem) -> Folder? {
        if case .folder(let folder) = item { folder } else { nil }
    }

    /// A folder of the list gets the icon picked on its card.
    private func changeIcon(of folderId: String, to icon: IconInfo?) {
        Task {
            if await viewModel.updateFolder(id: folderId, icon: icon) { onItemsChange() }
        }
    }

    private var folderMenuPresentations: FolderMenuPresentations {
        FolderMenuPresentations(
            isFolder: !viewModel.isRoot && !viewModel.isFavorites && !viewModel.isTag,
            folderTitle: viewModel.folder?.displayTitle ?? title,
            folder: viewModel.folder,
            rootTitle: rootTitle,
            settings: settings,
            repository: viewModel.repository,
            sheet: $folderSheet,
            confirmsDeletion: $confirmsFolderDeletion,
            onEdit: { title, icon in
                Task {
                    // The title and icon show in the side menu tree too.
                    if await viewModel.updateFolder(title: title, icon: icon) {
                        onItemsChange()
                    }
                }
            },
            onCreateIndex: { viewModel.indexFolder() },
            onMove: { targetId in
                Task {
                    if let newPath = await viewModel.moveFolder(to: targetId) {
                        // The back button now goes through the folders it's in after the move.
                        path = newPath.map(DocumentsRoute.folder)
                        // Its place in the side menu tree changed, not the items it shows.
                        onItemsChange()
                    }
                }
            },
            onDelete: {
                Task {
                    if await viewModel.deleteFolder(), !path.isEmpty {
                        path.removeLast()
                    }
                }
            }
        )
    }

    /// Goes back to a folder of the breadcrumb; nil is the root.
    private func navigate(toAncestor folder: Folder?) {
        guard let folder, let index = viewModel.ancestors.firstIndex(where: { $0.id == folder.id }) else {
            path = []
            return
        }
        path = viewModel.ancestors.prefix(through: index).map(DocumentsRoute.folder)
    }

    /// Creates an untitled document and opens it, straight into the editor.
    private func createDocument() {
        Task {
            if let document = await viewModel.createDocument() {
                path.append(DocumentsRoute.document(id: document.id, title: document.displayTitle))
            }
        }
    }
}

package enum FolderItem: Identifiable {
    case folder(Folder)
    case document(WrDocument)
    /// A presentation Claude Code published: selected, moved and favorited like a document,
    /// opened in the browser.
    case presentation(WebPresentation)
    /// A presentation made on this Mac with the local AI, opened in the browser.
    case localPresentation(LocalPresentation, isBeingWritten: Bool)

    /// What a new tab opens on to show this item; nil for a presentation, opened in the browser.
    package var tabPlace: TabPlace? {
        switch self {
        case .folder(let folder): .folder(id: folder.id)
        case .document(let document): .document(id: document.id, title: document.displayTitle)
        case .presentation, .localPresentation: nil
        }
    }

    package var id: String {
        switch self {
        case .folder(let folder): folder.id
        case .document(let document): document.id
        case .presentation(let presentation): presentation.id
        case .localPresentation(let presentation, _): presentation.id
        }
    }

    var isPresentation: Bool {
        switch self {
        case .presentation, .localPresentation: true
        case .folder, .document: false
        }
    }

    /// What is carried while dragging an item around the grid.
    struct Payload: Equatable {
        enum Kind: String {
            case folder
            case document
            case presentation
            case localPresentation
        }

        private static let prefix = "writeopia-item"

        let kind: Kind
        let id: String

        init(kind: Kind, id: String) {
            self.kind = kind
            self.id = id
        }

        /// Parses a dropped string. Text dragged from other apps is ignored.
        init?(_ rawValue: String) {
            let parts = rawValue.split(separator: ":", maxSplits: 2).map(String.init)
            guard parts.count == 3, parts[0] == Self.prefix, let kind = Kind(rawValue: parts[1]), !parts[2].isEmpty else {
                return nil
            }
            self.init(kind: kind, id: parts[2])
        }

        var rawValue: String { "\(Self.prefix):\(kind.rawValue):\(id)" }
    }

    var payload: Payload {
        switch self {
        case .folder(let folder): Payload(kind: .folder, id: folder.id)
        case .document(let document): Payload(kind: .document, id: document.id)
        case .presentation(let presentation): Payload(kind: .presentation, id: presentation.id)
        case .localPresentation(let presentation, _): Payload(kind: .localPresentation, id: presentation.id)
        }
    }

    var isFolder: Bool {
        if case .folder = self { true } else { false }
    }

    var isFavorite: Bool {
        switch self {
        case .folder(let folder): folder.favorite
        case .document(let document): document.isFavorite
        case .presentation(let presentation): presentation.favorite
        case .localPresentation(let presentation, _): presentation.isFavorite
        }
    }

    /// Where opening the item goes; nil for a presentation, opened in the browser.
    var route: DocumentsRoute? {
        switch self {
        case .folder(let folder): .folder(folder)
        case .document(let document): .document(id: document.id, title: document.displayTitle)
        case .presentation, .localPresentation: nil
        }
    }
}

/// Which tag's documents the screen lists: its name and its explanation.
private struct TagHeaderView: View {
    let tag: DocumentTag

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(Color(red: 1, green: 0.76, blue: 0.03))
                .frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text("Tag").font(.caption).foregroundStyle(.secondary)
                Text(tag.name).font(.title3.weight(.bold)).lineLimit(1)
                if !tag.description.isEmpty {
                    Text(tag.description).font(.footnote).foregroundStyle(.secondary)
                        .lineLimit(3)
                        .truncationMode(.tail)
                }
            }
            Spacer()
        }
        .padding(.horizontal)
        .padding(.top, 12)
        .accessibilityIdentifier("tagHeader")
    }
}

/// The presentation assistant over the folder it was opened from: the whole screen on iOS, a
/// sheet on the Mac.
private struct PresentationAssistantHost: ViewModifier {
    @Binding var viewModel: PresentationAssistantViewModel?

    func body(content: Content) -> some View {
        #if os(iOS)
        content.fullScreenCover(item: $viewModel) { assistant in
            PresentationAssistantView(viewModel: assistant) { viewModel = nil }
        }
        #else
        content.sheet(item: $viewModel) { assistant in
            PresentationAssistantView(viewModel: assistant) { viewModel = nil }
                .wrSheetSize(width: 640, height: 680)
        }
        #endif
    }
}
