import Foundation
import WrAI

/// Changing a presentation. Everything is saved and shown in an open browser at once; only
/// `addSlide` and `rewrite` ask the model.
public extension LocalPresentations {
    static let maxSlides = 40
    static let maxTextLength = 2000

    // MARK: - Texts

    func setTitle(_ title: String, of id: String) {
        change(id, typing: "title") { $0.title = String(title.prefix(Self.maxTextLength)) }
    }

    func setTheme(_ theme: String, of id: String) {
        change(id) { $0.theme.id = theme }
    }

    func setText(_ text: String, key: String, slide: String, of id: String) {
        change(id, slide: slide, typing: "\(slide)/\(key)") { slide in
            guard let index = slide.fields.firstIndex(where: { $0.key == key }) else { return }
            slide.fields[index].text = String(text.prefix(Self.maxTextLength))
            // Written by hand after the model couldn't.
            if slide.status == .failed, key != SlideCatalog.titleKey, !text.isEmpty { slide.status = .ready }
        }
    }

    /// How many characters fit in a text of the slide; nil when that isn't known.
    func limit(of key: String, in slide: Slide) -> Int? {
        catalog?.layouts.first { $0.id == slide.layout }?.limit(of: key)
    }

    /// The keys of the next text the slide's layout has room for; empty when it is full.
    func missingKeys(of slide: Slide) -> [String] {
        guard let layout = catalog?.layouts.first(where: { $0.id == slide.layout }) else { return [] }
        let keys = Set(slide.fields.map(\.key))
        for field in layout.fields {
            guard let count = field.count else {
                if !keys.contains(field.key) { return [field.key] }
                continue
            }
            for number in 1...count.upperBound {
                let item = field.parts?.map { "\(field.key)\(number)\($0.key)" } ?? ["\(field.key)\(number)"]
                if keys.isDisjoint(with: item) { return item }
            }
        }
        return []
    }

    /// One more empty text (or step) in the slide. An empty text doesn't show.
    func addText(to slide: String, of id: String) {
        change(id, slide: slide) { $0.fields += missingKeys(of: $0).map { .init($0, "") } }
    }

    // MARK: - Slides

    func removeSlide(_ slide: String, of id: String) {
        guard let deck = self[id]?.deck, deck.slides.count > 1 else { return }
        change(id) { $0.slides.removeAll { $0.id == slide } }
    }

    /// Moves the slide `offset` places, -1 being one earlier.
    func moveSlide(_ slide: String, by offset: Int, of id: String) {
        change(id) { deck in
            guard let from = deck.slides.firstIndex(where: { $0.id == slide }), deck.slides.indices.contains(from + offset) else { return }
            deck.slides.insert(deck.slides.remove(at: from), at: from + offset)
        }
    }

    // MARK: - Undoing

    func canUndo(_ id: String) -> Bool { history[id]?.undos.isEmpty == false }
    func canRedo(_ id: String) -> Bool { history[id]?.redos.isEmpty == false }

    func undo(_ id: String) {
        guard let deck = self[id]?.deck, let undone = history[id]?.undo(deck) else { return }
        update(id, undone)
    }

    func redo(_ id: String) {
        guard let deck = self[id]?.deck, let redone = history[id]?.redo(deck) else { return }
        update(id, redone)
    }

    // MARK: - Images
    //
    // The file of a removed image stays, to undo it, and is deleted when the app starts again.

    /// Puts an image in the slide, in place of the one it had.
    func setImage(_ data: Data, slide: String, of id: String) throws {
        guard let old = self[id]?.deck?.slides.first(where: { $0.id == slide }) else { return }
        let file = try SlideImageFile(data)
        try files.saveAsset(file.data, name: file.name, of: id)
        change(id, slide: slide) {
            $0.image = SlideImage(src: "assets/\(file.name)", alt: "", place: old.image?.place ?? .side)
        }
    }

    /// What the image shows, for people who can't see it.
    func setImageDescription(_ text: String, slide: String, of id: String) {
        change(id, slide: slide, typing: "\(slide)/image") { $0.image?.alt = String(text.prefix(Self.maxTextLength)) }
    }

    func setImagePlace(_ place: SlideImage.Place, slide: String, of id: String) {
        change(id, slide: slide) { $0.image?.place = place }
    }

    func removeImage(slide: String, of id: String) {
        change(id, slide: slide) { $0.image = nil }
    }

    /// Where the image of the slide is on this Mac.
    func imageFile(of slide: Slide, in id: String) -> URL? {
        slide.image.map { files.asset($0.name, of: id) }
    }

    // MARK: - With the model

    func isRewriting(_ slide: String, of id: String) -> Bool { rewriting.contains("\(id)/\(slide)") }

    /// Writes the texts of the slide again, as the person asks. The old ones stay until then, and
    /// when it fails.
    func rewrite(_ slide: String, asking wish: String, of id: String, ai: any StructuredGenerating) {
        let key = "\(id)/\(slide)"
        guard !rewriting.contains(key) else { return }
        rewriting.insert(key)
        edit(id, ai: ai, description: String(localized: "Rewriting a slide")) { library, generator, request in
            defer { library.rewriting.remove(key) }
            guard let deck = library[id]?.deck, let old = deck.slides.first(where: { $0.id == slide }) else { return true }
            let written = try await generator.write(old, of: deck, request: request, wish: wish)
            guard written.status == .ready else { return false }
            library.change(id, slide: slide) {
                $0.fields = written.fields
                $0.layout = written.layout
                $0.status = .ready
            }
            return true
        } onEnd: { $0.rewriting.remove(key) }
    }

    /// A new slide after `previous`, about what the person asks. It appears once written.
    func addSlide(_ wish: String, after previous: String, of id: String, ai: any StructuredGenerating) {
        edit(id, ai: ai, description: String(localized: "Writing a new slide")) { library, generator, request in
            guard let deck = library[id]?.deck, deck.slides.count < Self.maxSlides,
                  let planned = try await generator.plan(wish, after: previous, of: deck, request: request) else { return false }
            let written = try await generator.write(planned, of: deck, request: request, wish: wish)
            guard written.status == .ready else { return false }
            library.change(id) { deck in
                // At the end when the slide before it was removed meanwhile.
                let index = deck.slides.firstIndex { $0.id == previous }.map { $0 + 1 } ?? deck.slides.endIndex
                deck.slides.insert(written, at: index)
            }
            return true
        }
    }

    /// Runs `work` as an AI task; false from it means the model's answer couldn't be used.
    private func edit(
        _ id: String,
        ai: any StructuredGenerating,
        description: String,
        work: @escaping (LocalPresentations, PresentationGenerator, PresentationRequest) async throws -> Bool,
        onEnd: @escaping (LocalPresentations) -> Void = { _ in }
    ) {
        editFailures[id] = nil
        let task = newTask(for: id)
        aiTasks.enqueue(id: task, description: description) { [weak self] in
            guard let self, let catalog, let request = self[id]?.info.request else { return nil }
            defer { onEnd(self) }
            let failure = await Self.failure {
                try await work(self, PresentationGenerator(ai: ai, catalog: catalog), request)
                    ? nil : String(localized: "The local AI couldn't write this slide. Try again, or ask for it in another way.")
            }
            editFailures[id] = failure
            return failure
        }
    }

    // MARK: - Helpers

    /// `typing` names the text being typed in, so that a word isn't undone letter by letter.
    private func change(_ id: String, typing: String? = nil, _ change: (inout Deck) -> Void) {
        guard var deck = self[id]?.deck else { return }
        let before = deck
        change(&deck)
        guard deck != before else { return }
        history[id, default: EditHistory()].add(before: before, after: deck, typing: typing)
        update(id, deck)
    }

    private func change(_ id: String, slide: String, typing: String? = nil, _ change: (inout Slide) -> Void) {
        self.change(id, typing: typing) { deck in
            guard let index = deck.slides.firstIndex(where: { $0.id == slide }) else { return }
            change(&deck.slides[index])
        }
    }
}
