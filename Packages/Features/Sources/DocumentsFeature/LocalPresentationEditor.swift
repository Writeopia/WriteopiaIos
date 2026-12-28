#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WrAI
import WrDesign
import WrLocalPresentations
import WrModels
import WrTheme

/// Changes a presentation made on this Mac: its texts, slides, theme and images. There is nothing
/// to save: each change is kept, and shown in the browser, right away.
struct LocalPresentationEditor: View {
    let library: LocalPresentations
    let id: String
    /// Nil while no local model is set up: everything else still works.
    let ai: (any StructuredGenerating)?

    /// Something to ask the model, waiting for the person's words.
    private enum Wish: Equatable {
        case add(after: String)
        case rewrite(String)
    }

    @State private var wish: Wish?
    @State private var words = ""
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Undo", systemImage: "arrow.uturn.backward") { library.undo(id) }
                    .disabled(!library.canUndo(id))
                    .keyboardShortcut("z", modifiers: .command)
                    .accessibilityIdentifier("localPresentation.undo")
                Button("Redo", systemImage: "arrow.uturn.forward") { library.redo(id) }
                    .disabled(!library.canRedo(id))
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            .padding(.horizontal, WrTheme.Space.s300)
            .padding(.top, WrTheme.Space.s300)
            list
        }
    }

    private var list: some View {
        WrSheetList {
            if let deck = library[id]?.deck {
                Section {
                    TextField("Title", text: Binding(get: { deck.title }, set: { library.setTitle($0, of: id) }))
                    Picker("Theme", selection: Binding(get: { deck.theme.id }, set: { library.setTheme($0, of: id) })) {
                        ForEach(library.themes) { Text($0.id.capitalized).tag($0.id) }
                    }
                } footer: {
                    Text("Changes are saved and shown in the browser as you make them.")
                }
                ForEach(Array(deck.slides.enumerated()), id: \.element.id) { index, slide in
                    Section {
                        LocalSlideEditor(library: library, id: id, slide: slide, onError: { error = $0 })
                    } header: {
                        header(slide, index: index, count: deck.slides.count)
                    }
                }
            }
        }
        .alert(wishTitle, isPresented: Binding(get: { wish != nil }, set: { if !$0 { wish = nil } }), presenting: wish) { wish in
            TextField("What should it say?", text: $words)
            Button("Write", action: { ask(wish) })
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Your local AI writes it.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
        .onChange(of: library.editFailures[id]) { _, failure in
            if let failure { error = failure }
        }
    }

    private func header(_ slide: Slide, index: Int, count: Int) -> some View {
        HStack {
            Text("Slide \(index + 1)")
            if library.isRewriting(slide.id, of: id) || slide.status == .pending {
                ProgressView().controlSize(.small)
            } else if slide.status == .failed {
                Text("Not written").foregroundStyle(.red)
            }
            Spacer()
            Menu {
                Button("Move up") { library.moveSlide(slide.id, by: -1, of: id) }.disabled(index == 0)
                Button("Move down") { library.moveSlide(slide.id, by: 1, of: id) }.disabled(index == count - 1)
                Divider()
                Button("Add a slide after this one…") { start(.add(after: slide.id)) }
                    .disabled(ai == nil || count >= LocalPresentations.maxSlides)
                Button("Rewrite with AI…") { start(.rewrite(slide.id)) }
                    .disabled(ai == nil || slide.status == .pending || library.isRewriting(slide.id, of: id))
                Divider()
                Button("Delete slide", role: .destructive) { library.removeSlide(slide.id, of: id) }.disabled(count == 1)
            } label: {
                Label("Slide options", systemImage: "ellipsis").labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private var wishTitle: LocalizedStringKey {
        if case .rewrite = wish { "Rewrite this slide" } else { "Add a slide" }
    }

    private func start(_ wish: Wish) {
        words = ""
        self.wish = wish
    }

    private func ask(_ wish: Wish) {
        guard let ai else { return }
        switch wish {
        case .add(let previous): library.addSlide(words, after: previous, of: id, ai: ai)
        case .rewrite(let slide): library.rewrite(slide, asking: words, of: id, ai: ai)
        }
    }
}

/// The texts and the image of one slide.
private struct LocalSlideEditor: View {
    let library: LocalPresentations
    let id: String
    let slide: Slide
    let onError: (String) -> Void

    @State private var choosesImage = false
    @State private var isTargeted = false

    var body: some View {
        Group {
            ForEach(slide.fields, id: \.key) { field in
                TextField(
                    label(field.key),
                    text: Binding(get: { field.text }, set: { library.setText($0, key: field.key, slide: slide.id, of: id) }),
                    axis: .vertical
                )
                if let limit = library.limit(of: field.key, in: slide), field.text.count > limit {
                    Label("This may be too long for the slide: \(field.text.count) characters, and \(limit) fit.", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            if slide.status != .pending, !library.missingKeys(of: slide).isEmpty {
                Button("Add text", systemImage: "plus") { library.addText(to: slide.id, of: id) }
            }
        }
        .disabled(library.isRewriting(slide.id, of: id))

        image
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                return setImage(from: url)
            } isTargeted: { isTargeted = $0 }
            .listRowBackground(isTargeted ? Color.accentColor.opacity(0.15) : nil)
            .fileImporter(isPresented: $choosesImage, allowedContentTypes: [.image]) { result in
                switch result {
                case .success(let url): setImage(from: url)
                case .failure(let error): onError(error.localizedDescription)
                }
            }
    }

    /// The name of a text: `title`, `point2`, `step1Label`.
    private func label(_ key: String) -> String {
        guard let match = key.wholeMatch(of: /([a-z]+)(\d+)([A-Z][a-z]+)?/), let number = Int(match.2) else {
            return switch key {
            case "title": String(localized: "Title")
            case "subtitle": String(localized: "Subtitle")
            case "text": String(localized: "Text")
            case "number": String(localized: "Number")
            case "quote": String(localized: "Quote")
            case "author": String(localized: "Author")
            default: WebPresentationField(key: key, text: "").label
            }
        }
        return switch (match.1, match.3) {
        case ("point", nil): String(localized: "Point \(number)")
        case ("step", "Label"): String(localized: "Step \(number): name")
        case ("step", "Text"): String(localized: "Step \(number): text")
        case ("card", "Label"): String(localized: "Card \(number): name")
        case ("card", "Text"): String(localized: "Card \(number): text")
        case ("side", "Label"): String(localized: "Side \(number): name")
        case ("side", "Text"): String(localized: "Side \(number): text")
        default: WebPresentationField(key: key, text: "").label
        }
    }

    @ViewBuilder
    private var image: some View {
        if let image = slide.image {
            HStack(alignment: .top, spacing: 12) {
                AsyncImage(url: library.imageFile(of: slide, in: id)) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                    .frame(width: 120, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                VStack(alignment: .leading) {
                    TextField(
                        "Describe the image",
                        text: Binding(get: { image.alt }, set: { library.setImageDescription($0, slide: slide.id, of: id) })
                    )
                    .help("For people who can't see it")
                    Picker("Place", selection: Binding(get: { image.place }, set: { library.setImagePlace($0, slide: slide.id, of: id) })) {
                        Text("Beside the text").tag(SlideImage.Place.side)
                        Text("Behind the text").tag(SlideImage.Place.background)
                    }
                    HStack {
                        Button("Replace…") { choosesImage = true }
                        Button("Remove", role: .destructive) { library.removeImage(slide: slide.id, of: id) }
                    }
                }
            }
        } else {
            HStack {
                Button("Add image…", systemImage: "photo") { choosesImage = true }
                    .accessibilityIdentifier("localPresentation.addImage")
                Button("Paste", action: paste)
                Spacer()
                Text("or drop one here").foregroundStyle(.secondary)
            }
        }
    }

    @discardableResult
    private func setImage(from url: URL) -> Bool {
        // A file the person picked can be read only between these two.
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try library.setImage(Data(contentsOf: url), slide: slide.id, of: id)
            return true
        } catch {
            onError(error.localizedDescription)
            return false
        }
    }

    private func paste() {
        let pasteboard = NSPasteboard.general
        // A file copied in Finder also offers its icon as an image, so the file goes first.
        if let url = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])?.first as? URL {
            setImage(from: url)
        } else if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) {
            do { try library.setImage(data, slide: slide.id, of: id) } catch { onError(error.localizedDescription) }
        } else {
            onError(String(localized: "There is no image to paste."))
        }
    }
}
#endif
