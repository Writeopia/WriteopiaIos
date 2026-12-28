import Foundation

/// The changes the person can undo in one presentation, while the app runs.
struct EditHistory {
    /// One change, as the deck before and after it.
    struct Step {
        let before: Deck
        var after: Deck
        /// What was typed in; nil for anything that isn't typing.
        let typing: String?
        var time: ContinuousClock.Instant
    }

    static let limit = 100
    /// Typing on in the same text, with pauses shorter than this, is one step.
    static let pause = Duration.seconds(2)

    private(set) var undos: [Step] = []
    private(set) var redos: [Step] = []

    mutating func add(before: Deck, after: Deck, typing: String?, now: ContinuousClock.Instant = .now) {
        // After an undo, typing starts a new step.
        if let typing, redos.isEmpty, let last = undos.last, last.typing == typing, now - last.time < Self.pause {
            undos[undos.count - 1].after = after
            undos[undos.count - 1].time = now
        } else {
            undos.append(Step(before: before, after: after, typing: typing, time: now))
            undos.removeFirst(max(undos.count - Self.limit, 0))
        }
        redos = []
    }

    /// `deck` without the last change; nil when there is none.
    mutating func undo(_ deck: Deck) -> Deck? {
        guard let step = undos.popLast() else { return nil }
        redos.append(step)
        return deck.changed(from: step.after, to: step.before)
    }

    mutating func redo(_ deck: Deck) -> Deck? {
        guard let step = redos.popLast() else { return nil }
        undos.append(step)
        return deck.changed(from: step.before, to: step.after)
    }
}

extension Deck {
    /// This deck with only what differs between `old` and `new`: the model may have written other
    /// texts since, and those stay.
    func changed(from old: Deck, to new: Deck) -> Deck {
        var deck = self
        if old.title != new.title { deck.title = new.title }
        if old.theme != new.theme { deck.theme = new.theme }
        guard old.slides != new.slides else { return deck }

        func find(_ id: String, in slides: [Slide]) -> Slide? { slides.first { $0.id == id } }
        let slides = new.slides.compactMap { slide -> Slide? in
            guard let before = find(slide.id, in: old.slides) else { return slide }
            return find(slide.id, in: self.slides)?.changed(from: before, to: slide)
        }
        let known = Set((old.slides + new.slides).map(\.id))
        deck.slides = slides + self.slides.filter { !known.contains($0.id) }
        return deck
    }
}

private extension Slide {
    func changed(from old: Slide, to new: Slide) -> Slide {
        var slide = self
        if old.layout != new.layout { slide.layout = new.layout }
        if old.image != new.image { slide.image = new.image }
        if old.status != new.status, status == old.status { slide.status = new.status }
        guard old.fields != new.fields else { return slide }

        func text(_ key: String, in fields: [Field]) -> String? { fields.first { $0.key == key }?.text }
        let fields = new.fields.map { field in
            let isChanged = text(field.key, in: old.fields) != field.text
            return Field(field.key, isChanged ? field.text : text(field.key, in: self.fields) ?? field.text)
        }
        let known = Set((old.fields + new.fields).map(\.key))
        slide.fields = fields + self.fields.filter { !known.contains($0.key) }
        return slide
    }
}
