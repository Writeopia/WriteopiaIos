import SwiftUI
import WrDesign
import WriteopiaUI
import WrModels
import WrTheme
#if canImport(UIKit)
import UIKit
#endif

/// The size of the cards of folders and documents. The Mac and the iPad have room for large
/// cards; phones keep the compact ones, like the adaptive grids of the Compose app (220 on
/// desktop, 150 on phones).
enum CardSize {
    static var isLarge: Bool {
        #if os(macOS)
        true
        #else
        UIDevice.current.userInterfaceIdiom == .pad
        #endif
    }

    /// Cards are at least this wide and fill the width, so wider windows get more columns.
    static var minWidth: CGFloat { isLarge ? 280 : 150 }
    /// Height of a card of the grid without a header.
    static var minHeight: CGFloat { isLarge ? 200 : 150 }
    /// Height of the colored header of a card, and of its picture header.
    static var colorHeaderHeight: CGFloat { isLarge ? 88 : 70 }
    static var pictureHeaderHeight: CGFloat { isLarge ? 124 : 96 }
    static var padding: CGFloat { isLarge ? 16 : 14 }
}

/// A folder or a document in the folder grid, the staggered grid or the list.
struct ItemCard: View {
    enum Style {
        case grid
        case staggered
        case row
    }

    let item: FolderItem
    let isDropTarget: Bool
    var isSelected = false
    var style: Style = .grid
    /// Marks the documents changed on this device since their last sync, like the cloud icon
    /// of `NotesCardsScreen` in the Compose app.
    var showsSyncState = false
    /// With it, the icon of a folder opens the icon picker, like the icon of a folder card in
    /// the Compose app. Without it (a drag preview) the icon is just drawn.
    var onFolderIconPick: ((IconInfo?) -> Void)?
    /// With it, a folder card shows the "more" button at its top right that opens the edition
    /// sheet of the folder, like the one of `FolderItem` in the Compose app.
    var onFolderEdit: (() -> Void)?
    /// With it, a presentation card shows the "more" button at its top right with its actions
    /// (open, copy link, edit, unpublish), like the menu of a presentation card in the Compose app.
    var presentationActions: PresentationActions?
    /// The same for a presentation made on this Mac.
    var localPresentationActions: LocalPresentationActions?

    var body: some View {
        Group {
            if style == .row {
                row
            } else {
                card
            }
        }
        .background(
            isDropTarget || isSelected ? WrTheme.Colors.accent.opacity(0.15) : WrTheme.Colors.bgRaised,
            in: RoundedRectangle(cornerRadius: cornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(
                    isDropTarget || isSelected ? WrTheme.Colors.accent : WrTheme.Colors.borderDefault,
                    lineWidth: isDropTarget || isSelected ? 2 : 1
                )
        }
        .overlay(alignment: style == .row ? .trailing : .topTrailing) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(WrTheme.Colors.accent)
                    .padding(style == .row ? 12 : 8)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.snappy, value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .scaleEffect(isDropTarget ? (style == .row ? 1.02 : 1.04) : 1)
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
    }

    private var cornerRadius: CGFloat { style == .row ? 12 : 16 }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            // A document with a header, a picture or a color, shows it across the top of the
            // card, with the title on it, like `HeaderPreviewDrawer` of the Compose app.
            if let headerImageURL {
                header {
                    HeaderImageView(url: headerImageURL)
                        // A soft fade under the title keeps it readable on any picture.
                        .overlay {
                            LinearGradient(
                                colors: [.clear, WrTheme.Colors.bgApp.opacity(0.75)],
                                startPoint: .center,
                                endPoint: .bottom
                            )
                        }
                }
            } else if let headerColor {
                header { headerColor }
            }

            VStack(alignment: .leading, spacing: 8) {
                if !hasHeader {
                    HStack(alignment: .top) {
                        iconImage
                            .font(.title2)
                        Spacer()
                        badges
                    }

                    titleText
                }

                if let preview, !preview.isEmpty {
                    Text(preview)
                        .font(.caption)
                        .foregroundStyle(WrTheme.Colors.textTertiary)
                        .lineLimit(style == .staggered ? 10 : 3)
                        .multilineTextAlignment(.leading)
                }

                if style == .grid {
                    Spacer(minLength: 0)
                }

                footer
                    .font(.caption2)
                    .foregroundStyle(WrTheme.Colors.textTertiary)
            }
            .padding(CardSize.padding)
        }
        .frame(maxWidth: .infinity, minHeight: style == .grid ? CardSize.minHeight : nil, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }

    private func header<Background: View>(@ViewBuilder background: () -> Background) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            iconImage
                .font(.title3)
            titleText
        }
        .padding(CardSize.padding)
        .frame(
            maxWidth: .infinity,
            minHeight: headerImageURL == nil ? CardSize.colorHeaderHeight : CardSize.pictureHeaderHeight,
            alignment: .bottomLeading
        )
        .background(background())
        .clipped()
        .overlay(alignment: .topTrailing) {
            badges
                .padding(8)
        }
    }

    private var titleText: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(WrTheme.Colors.textSecondary)
            .lineLimit(style == .staggered ? 4 : 2)
            .multilineTextAlignment(.leading)
    }

    /// The favorite star and the sync indicator, at the top right of the card, and the
    /// "more" button of a folder.
    private var badges: some View {
        HStack(spacing: 6) {
            favoriteStar
            syncIndicator
            editButton
            presentationMenu
        }
    }

    /// The actions of a presentation, behind its "more" button. Hidden while the card is selected.
    @ViewBuilder
    private var presentationMenu: some View {
        if case .presentation(let presentation) = item, let presentationActions {
            moreMenu { PresentationActionButtons(presentation: presentation, actions: presentationActions) }
        } else if case .localPresentation(let presentation, let isBeingWritten) = item, let localPresentationActions {
            moreMenu {
                LocalPresentationActionButtons(
                    presentation: presentation, isBeingWritten: isBeingWritten, actions: localPresentationActions
                )
            }
        }
    }

    private func moreMenu<Actions: View>(@ViewBuilder actions: () -> Actions) -> some View {
        Menu(content: actions) {
            Image(systemName: "ellipsis")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(WrTheme.Colors.textTertiary)
                .frame(width: 28, height: 24)
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .opacity(isSelected ? 0 : 1)
        .disabled(isSelected)
        .help("Presentation options")
        .accessibilityLabel("Presentation options")
        .accessibilityIdentifier("presentationCard.more")
    }

    /// Opens the edition sheet of a folder (name and icon). Hidden while the card is selected,
    /// where the checkmark takes its place.
    @ViewBuilder
    private var editButton: some View {
        if case .folder = item, let onFolderEdit {
            Button(action: onFolderEdit) {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WrTheme.Colors.textTertiary)
                    .frame(width: 28, height: 24)
                    .contentShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .opacity(isSelected ? 0 : 1)
            .disabled(isSelected)
            .help("Edit folder")
            .accessibilityLabel("Edit folder")
            .accessibilityIdentifier("folderCard.edit")
        }
    }

    @ViewBuilder
    private var favoriteStar: some View {
        if isFavorite {
            Image(systemName: "star.fill")
                .font(.caption)
                .foregroundStyle(.yellow)
        }
    }

    /// Shown while the document has changes that were not sent to the backend yet.
    @ViewBuilder
    private var syncIndicator: some View {
        if needsSync {
            Image(systemName: "icloud.and.arrow.up")
                .font(.caption)
                .foregroundStyle(WrTheme.Colors.textTertiary)
                .accessibilityLabel("Not synced")
        }
    }

    private var row: some View {
        HStack(spacing: 12) {
            iconImage
                .font(.title3)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(WrTheme.Colors.textSecondary)
                        .lineLimit(1)
                    favoriteStar
                    syncIndicator
                }
                if let preview, !preview.isEmpty {
                    Text(preview)
                        .font(.subheadline)
                        .foregroundStyle(WrTheme.Colors.textTertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            footer
                .font(.caption)
                .foregroundStyle(WrTheme.Colors.textTertiary)
                .opacity(isSelected ? 0 : 1)

            editButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var iconImage: some View {
        switch item {
        case .folder(let folder):
            if let onFolderIconPick {
                FolderIconButton(icon: folder.icon, isDropTarget: isDropTarget, onPick: onFolderIconPick)
            } else {
                FolderIconImage(icon: folder.icon, isDropTarget: isDropTarget)
            }
        case .document(let document):
            DocumentIconImage(icon: document.icon)
        case .presentation, .localPresentation:
            Image(systemName: "play.rectangle.fill")
                .foregroundStyle(WrTheme.Colors.accent)
        }
    }

    private var title: String {
        switch item {
        case .folder(let folder): folder.displayTitle
        case .document(let document): document.displayTitle
        case .presentation(let presentation): presentation.title.isEmpty ? String(localized: "Untitled presentation") : presentation.title
        case .localPresentation(let presentation, _): presentation.title
        }
    }

    private var isFavorite: Bool { item.isFavorite }

    /// A document of a synced space with changes made since its last sync.
    var needsSync: Bool {
        guard showsSyncState, case .document(let document) = item else { return false }
        return document.isOutdated
    }

    private var preview: String? {
        switch item {
        case .document(let document): document.preview
        case .presentation: String(localized: "Presentation · on the web")
        case .localPresentation(let presentation, let isBeingWritten):
            if isBeingWritten {
                String(localized: "Being written…")
            } else if presentation.isFinished {
                String(localized: "Presentation · on this Mac")
            } else {
                String(localized: "Not finished")
            }
        case .folder: nil
        }
    }

    private var headerColor: Color? {
        if case .document(let document) = item { document.headerColor.map { Color(argb: $0) } } else { nil }
    }

    private var headerImageURL: URL? {
        if case .document(let document) = item { document.headerImageURL } else { nil }
    }

    private var hasHeader: Bool { headerImageURL != nil || headerColor != nil }

    @ViewBuilder
    private var footer: some View {
        switch item {
        case .folder(let folder):
            if let lastUpdatedAt = folder.lastUpdatedAt {
                Text(lastUpdatedAt, format: .relative(presentation: .named))
            }
        case .document(let document):
            if document.lastUpdatedAt > 0 {
                Text(document.lastUpdatedDate, format: .relative(presentation: .named))
            }
        case .presentation(let presentation):
            if presentation.updatedAt > 0 {
                Text(Date(timeIntervalSince1970: TimeInterval(presentation.updatedAt) / 1000), format: .relative(presentation: .named))
            }
        case .localPresentation(let presentation, _):
            Text(presentation.updatedAt, format: .relative(presentation: .named))
        }
    }
}

extension View {
    /// Marks the view as the origin of a zoom into the screen pushed from it, like the shared
    /// element transition of the Compose app. iOS 18 has the transition; the Mac has no zoom for
    /// a pushed screen (`NavigationTransition.zoom` is unavailable there), and older iOS keeps
    /// the default push.
    @ViewBuilder
    func zoomTransitionSource(id: String, in namespace: Namespace.ID?, enabled: Bool) -> some View {
        #if os(iOS)
        if enabled, let namespace, #available(iOS 18, *) {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Zooms the pushed screen out of the view marked with `zoomTransitionSource`.
    @ViewBuilder
    func zoomTransition(sourceID: String, in namespace: Namespace.ID) -> some View {
        #if os(iOS)
        if #available(iOS 18, *) {
            navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// On the Mac, a right click on a card offers to open it in a new tab, and on a folder to
    /// edit it, like the edition dialog of a folder card in the Compose desktop app. On iOS a long
    /// press starts a drag instead.
    @ViewBuilder
    package func itemContextMenu(
        _ item: FolderItem,
        openInNewTab: (() -> Void)?,
        onEdit: ((Folder) -> Void)? = nil,
        onCreateIndex: ((Folder) -> Void)? = nil
    ) -> some View {
        #if os(macOS)
        if (item.isFolder && onEdit != nil) || openInNewTab != nil {
            contextMenu {
                if let openInNewTab {
                    Button {
                        openInNewTab()
                    } label: {
                        Label("Open in New Tab", systemImage: "plus.square.on.square")
                    }
                }
                if case .folder(let folder) = item, let onEdit {
                    Button {
                        onEdit(folder)
                    } label: {
                        Label("Edit folder…", systemImage: "pencil")
                    }
                }
                if case .folder(let folder) = item, let onCreateIndex {
                    Button {
                        onCreateIndex(folder)
                    } label: {
                        Label("Create Index", systemImage: "list.bullet.rectangle")
                    }
                }
            }
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Cmd+click opens in a new tab, like a browser, instead of the plain click's navigation.
    @ViewBuilder
    package func openInNewTabOnCommandClick(_ openInNewTab: (() -> Void)?) -> some View {
        #if os(macOS)
        if let openInNewTab {
            highPriorityGesture(TapGesture().modifiers(.command).onEnded { openInNewTab() })
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Makes folder cards accept dragged items. Documents are not drop targets.
    @ViewBuilder
    func folderDropDestination(
        _ item: FolderItem,
        onDrop: @escaping (String, Folder) -> Void,
        isTargeted: @escaping (Bool) -> Void
    ) -> some View {
        if case .folder(let folder) = item {
            dropDestination(for: String.self) { payloads, _ in
                guard let payload = payloads.first,
                      let dragged = FolderItem.Payload(payload),
                      dragged.id != folder.id
                else { return false }

                onDrop(payload, folder)
                return true
            } isTargeted: { targeted in
                isTargeted(targeted)
            }
        } else {
            self
        }
    }
}

public struct DocumentRow: View {
    let document: WrDocument

    public init(document: WrDocument) {
        self.document = document
    }

    public var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(document.displayTitle)
                        .font(.body.weight(.medium))
                        .foregroundStyle(WrTheme.Colors.textSecondary)
                        .lineLimit(1)
                    if document.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                    }
                }

                if !document.preview.isEmpty {
                    Text(document.preview)
                        .font(.subheadline)
                        .foregroundStyle(WrTheme.Colors.textTertiary)
                        .lineLimit(2)
                }

                if document.lastUpdatedAt > 0 {
                    Text(document.lastUpdatedDate, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(WrTheme.Colors.textTertiary)
                }
            }
        } icon: {
            Image(systemName: "doc.text")
                .foregroundStyle(WrTheme.Colors.textTertiary)
        }
    }
}
