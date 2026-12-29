import CoreGraphics
import Foundation
import ImageIO
@testable import LangoTrace
import XCTest

final class PhotoDisplayImageLoaderTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoDisplayImageLoaderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        temporaryDirectory = nil
    }

    func testLoadDataDownsamplesImageToRequestedBound() throws {
        let sourceURL = temporaryDirectory.appendingPathComponent("source.jpg")
        try makeJPEG(width: 1_000, height: 700).write(to: sourceURL)

        guard let data = PhotoDisplayImageLoader.loadData(from: [sourceURL], maxPixelSize: 128),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else {
            return XCTFail("Expected a downsampled JPEG")
        }

        XCTAssertLessThanOrEqual(max(width, height), 128)
    }

    func testLoadDataFallsBackToNextCandidateWhenFirstURLIsUnavailable() throws {
        let missingURL = temporaryDirectory.appendingPathComponent("missing.jpg")
        let validURL = temporaryDirectory.appendingPathComponent("valid.jpg")
        try makeJPEG(width: 320, height: 240).write(to: validURL)

        let data = PhotoDisplayImageLoader.loadData(
            from: [missingURL, validURL],
            maxPixelSize: 64
        )

        XCTAssertNotNil(data)
    }

    func testLoadDataReturnsNilWhenAllCandidatesAreUnavailable() {
        let missingURL = temporaryDirectory.appendingPathComponent("missing.jpg")

        XCTAssertNil(PhotoDisplayImageLoader.loadData(from: [missingURL], maxPixelSize: 128))
    }

    private func makeJPEG(width: Int, height: Int) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "PhotoDisplayImageLoaderTests", code: 1)
        }
        context.setFillColor(CGColor(gray: 0.75, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else {
            throw NSError(domain: "PhotoDisplayImageLoaderTests", code: 1)
        }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            "public.jpeg" as CFString,
            1,
            nil
        ) else {
            throw NSError(domain: "PhotoDisplayImageLoaderTests", code: 2)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "PhotoDisplayImageLoaderTests", code: 3)
        }
        return output as Data
    }
}
