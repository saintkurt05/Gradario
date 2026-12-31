import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ReceiptImageError: LocalizedError {
    case unreadable
    var errorDescription: String? { "This file isn't a picture the app can read. Choose a screenshot or photo." }
}

/// Official grade screenshots, small enough to travel in every backup.
enum ReceiptImage {
    /// Pixels on the long side. Smaller pictures keep their size.
    static let maxPixels = 2000
    private static let quality = 0.7

    /// A readable JPEG made from any photo. Throws when the data isn't an image.
    /// The picture is redrawn, so location and other details stored with the photo are left behind.
    static func prepared(from data: Data) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // turns the pixels upright
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ]
        // White behind transparent parts, which JPEG would otherwise turn black.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw ReceiptImageError.unreadable }
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        canvas.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        canvas.fill(frame)
        canvas.draw(image, in: frame)

        let output = NSMutableData()
        guard let flat = canvas.makeImage(),
              let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ReceiptImageError.unreadable
        }
        CGImageDestinationAddImage(destination, flat, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ReceiptImageError.unreadable }
        return output as Data
    }
}
