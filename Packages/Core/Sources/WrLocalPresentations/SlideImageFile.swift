import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An image as it is kept for a slide: no larger than a slide needs, in a format every browser
/// shows, and without what the camera wrote in it (where the picture was taken).
struct SlideImageFile {
    static let maxPixels = 2560

    let data: Data
    let name: String

    /// Reads what the system can (JPEG, PNG, HEIC, WebP, TIFF…). SVG isn't among them: it can hold scripts.
    init(_ original: Data) throws {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maxPixels,
            // Turned the way the camera was held: the new file doesn't say.
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let source = CGImageSourceCreateWithData(original as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw UnreadableImage() }

        let isOpaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let type: UTType = isOpaque ? .jpeg : .png
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else {
            throw UnreadableImage()
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw UnreadableImage() }
        data = output as Data
        name = "\(UUID().uuidString.lowercased()).\(isOpaque ? "jpg" : "png")"
    }

    static func type(of name: String) -> String { name.hasSuffix(".png") ? "image/png" : "image/jpeg" }
}

struct UnreadableImage: LocalizedError {
    var errorDescription: String? { String(localized: "This image can't be read. Use a JPEG, PNG, HEIC or WebP file.") }
}
