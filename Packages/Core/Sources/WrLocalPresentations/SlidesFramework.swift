import Foundation

/// The slide framework bundled in the app: the same files for every presentation, never generated.
public struct SlidesFramework: Sendable {
    public static let bundled = SlidesFramework(
        folder: Bundle.module.url(forResource: "Slides", withExtension: nil) ?? Bundle.module.bundleURL
    )

    /// The files a page may ask for, with their types.
    static let served = [
        "index.html": "text/html; charset=utf-8",
        "slides.js": "text/javascript; charset=utf-8",
        "slides.css": "text/css; charset=utf-8",
    ]

    let folder: URL

    func data(_ file: String) throws -> Data {
        try Data(contentsOf: folder.appending(path: file))
    }

    public func catalog() throws -> SlideCatalog {
        try JSONDecoder().decode(SlideCatalog.self, from: data("catalog.json"))
    }

    /// `deck` as one HTML file that opens anywhere, without the app or the internet. `asset` reads
    /// the image with a name.
    public func export(_ deck: Deck, asset: (String) throws -> Data) throws -> Data {
        var deck = deck
        for index in deck.slides.indices {
            guard let image = deck.slides[index].image else { continue }
            let data = try asset(image.name).base64EncodedString()
            deck.slides[index].image?.src = "data:\(SlideImageFile.type(of: image.name));base64,\(data)"
        }
        let page = String(decoding: try data("standalone.html"), as: UTF8.self)
        let place = #"id="writeopia-content">"#
        guard let range = page.range(of: place) else { throw CocoaError(.fileReadCorruptFile) }
        // No text can close the script element.
        let json = String(decoding: try JSONEncoder().encode(deck), as: UTF8.self)
            .replacingOccurrences(of: "<", with: "\\u003c")
        return Data(page.replacingCharacters(in: range, with: place + json).utf8)
    }
}
