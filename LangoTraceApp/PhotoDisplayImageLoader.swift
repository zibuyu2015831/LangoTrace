import CoreGraphics
import Foundation
import ImageIO

/// Loads a local photo display candidate without materializing its full source image.
///
/// ImageIO performs the decode at the requested bound. The caller can provide more
/// than one URL so a missing derived thumbnail falls back to the original artifact.
enum PhotoDisplayImageLoader {
    static func loadData(from urls: [URL], maxPixelSize: Int) -> Data? {
        let maxPixelSize = max(1, maxPixelSize)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCache: false,
        ]

        for url in urls {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { continue }

            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                output,
                "public.jpeg" as CFString,
                1,
                nil
            ) else { continue }
            CGImageDestinationAddImage(
                destination,
                image,
                [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary
            )
            guard CGImageDestinationFinalize(destination) else { continue }
            return output as Data
        }
        return nil
    }
}
