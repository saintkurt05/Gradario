import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import KurtsTracker

final class ReceiptImageTests: XCTestCase {
    /// A page of small text, like a phone screenshot of the grades.
    private func page(_ width: Int, _ height: Int, opaque: Bool = true) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            if opaque { UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
            for y in stride(from: 40, to: height - 60, by: 70) {
                ("SCPROG\(y)  3.0 units  Final 3.5" as NSString).draw(at: CGPoint(x: 30, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 40)])
            }
        }
    }
    private func properties(_ data: Data) throws -> [CFString: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    func testScreenshotBecomesASmallJPEG() throws {
        let data = try ReceiptImage.prepared(from: XCTUnwrap(page(1206, 2622).pngData()))
        let info = try properties(data)
        XCTAssertEqual(info[kCGImagePropertyPixelHeight] as? Int, 2000)
        XCTAssertEqual(try XCTUnwrap(info[kCGImagePropertyPixelWidth] as? Int), 920, accuracy: 1) // 1206 × 2000 ÷ 2622 = 919.9
        XCTAssertLessThan(data.count, 700_000)
        XCTAssertGreaterThan(data.count, 10_000)
    }

    func testSmallPictureKeepsItsSizeAndTransparencyTurnsWhite() throws {
        let data = try ReceiptImage.prepared(from: XCTUnwrap(page(300, 200, opaque: false).pngData()))
        let info = try properties(data)
        XCTAssertEqual(info[kCGImagePropertyPixelWidth] as? Int, 300)
        XCTAssertEqual(info[kCGImagePropertyPixelHeight] as? Int, 200)
        let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(try XCTUnwrap(image.cropping(to: CGRect(x: 2, y: 2, width: 1, height: 1))), in: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertGreaterThan(pixel[0], 245)
    }

    func testSidewaysPhotoIsTurnedAndLosesItsLocation() throws {
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil))
        let details: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 14.56, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "private"]
        ]
        CGImageDestinationAddImage(destination, try XCTUnwrap(page(800, 400).cgImage), details as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        XCTAssertNotNil(try properties(output as Data)[kCGImagePropertyGPSDictionary])

        let info = try properties(ReceiptImage.prepared(from: output as Data))
        XCTAssertEqual(info[kCGImagePropertyPixelWidth] as? Int, 400)
        XCTAssertEqual(info[kCGImagePropertyPixelHeight] as? Int, 800)
        XCTAssertEqual(info[kCGImagePropertyOrientation] as? Int ?? 1, 1)
        XCTAssertNil(info[kCGImagePropertyGPSDictionary])
        XCTAssertNil((info[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifUserComment])
    }

    func testOtherFilesAreRefused() {
        for data in [Data(), Data("hello".utf8)] {
            XCTAssertThrowsError(try ReceiptImage.prepared(from: data)) {
                XCTAssertEqual($0.localizedDescription, "This file isn't a picture the app can read. Choose a screenshot or photo.")
            }
        }
    }
}
