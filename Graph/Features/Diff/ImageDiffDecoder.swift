import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import QuickLookThumbnailing

/// Decoded visual asset ready to render on screen (Sendable via immutable `CGImage`).
struct DecodedVisual: @unchecked Sendable {
    let image: CGImage
    let pixelWidth: Int
    let pixelHeight: Int
    let formatLabel: String
    let colorSpaceName: String?
    let hasAlpha: Bool
    let pageCount: Int

    var dimensionsLabel: String { "\(pixelWidth) × \(pixelHeight)" }
}

/// Output of pixel-level comparison between side A and side B.
struct PixelDiffResult: @unchecked Sendable {
    let image: CGImage
    let changedPixels: Int
    let totalPixels: Int

    var changedPercentage: Double {
        guard totalPixels > 0 else { return 0 }
        return (Double(changedPixels) / Double(totalPixels)) * 100.0
    }

    var summaryLabel: String {
        if changedPixels == 0 { return "Pixels identical" }
        if changedPercentage < 0.01 { return "< 0.01% pixels changed" }
        return String(format: "%.2f%% pixels changed", changedPercentage)
    }
}

/// Decodes raster images, SVGs, PDFs, and pixel diffs off the main thread with a memory-bounded LRU cache.
enum ImageDiffDecoder {
    private final class CacheEntry: NSObject {
        let visual: DecodedVisual
        init(_ visual: DecodedVisual) { self.visual = visual }
    }

    private static let cache: NSCache<NSString, CacheEntry> = {
        let c = NSCache<NSString, CacheEntry>()
        c.totalCostLimit = 64 * 1024 * 1024 // 64 MB cap
        c.countLimit = 48
        return c
    }()

    private static let maxRasterDimension = 4096
    private static let maxPDFDimension: CGFloat = 2400
    private static let maxSVGDimension: CGFloat = 2048
    private static let maxDiffDimension = 1600

    /// Decodes one side of a visual diff (`kind`: `.rasterImage`, `.pdf`, or `.svg`).
    static func decode(
        side: BinarySideData,
        kind: BinaryAssetKind,
        formatLabel: String,
        pageIndex: Int = 0
    ) async -> DecodedVisual? {
        guard side.exists, !side.isTooLargeForPreview, let data = side.data, !data.isEmpty else {
            return nil
        }

        let cacheKey: NSString? = side.sha256.map { "\($0)|\(kind.rawValue)|\(pageIndex)" as NSString }
        if let cacheKey, let hit = cache.object(forKey: cacheKey) {
            return hit.visual
        }

        let decoded: DecodedVisual?
        switch kind {
        case .rasterImage:
            decoded = await Task.detached(priority: .userInitiated) {
                decodeRaster(data: data, formatLabel: formatLabel)
            }.value
        case .pdf:
            decoded = await Task.detached(priority: .userInitiated) {
                decodePDF(data: data, pageIndex: pageIndex)
            }.value
        case .svg:
            decoded = await decodeSVG(data: data)
        case .otherBinary:
            decoded = nil
        }

        if let decoded, let cacheKey, !Task.isCancelled {
            let cost = max(1, decoded.image.width * decoded.image.height * 4)
            cache.setObject(CacheEntry(decoded), forKey: cacheKey, cost: cost)
        }
        return decoded
    }

    /// Computes a highlighted pixel-difference image off the main thread.
    static func computeDifference(a: CGImage, b: CGImage) async -> PixelDiffResult? {
        await Task.detached(priority: .userInitiated) {
            computeDifferenceSync(a: a, b: b)
        }.value
    }

    // MARK: - Raster (ImageIO)

    private static func decodeRaster(data: Data, formatLabel: String) -> DecodedVisual? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawW = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
        let rawH = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        let orientation = (props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let hasAlpha = (props?[kCGImagePropertyHasAlpha] as? NSNumber)?.boolValue ?? false
        let colorModel = props?[kCGImagePropertyColorModel] as? String
        let profile = props?[kCGImagePropertyProfileName] as? String

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxRasterDimension,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let swapped = (orientation >= 5 && orientation <= 8)
        let pixelW = swapped ? (rawH ?? image.width) : (rawW ?? image.width)
        let pixelH = swapped ? (rawW ?? image.height) : (rawH ?? image.height)

        return DecodedVisual(
            image: image,
            pixelWidth: pixelW,
            pixelHeight: pixelH,
            formatLabel: formatLabel,
            colorSpaceName: profile ?? colorModel,
            hasAlpha: hasAlpha,
            pageCount: 1
        )
    }

    // MARK: - PDF (PDFKit)

    private static func decodePDF(data: Data, pageIndex: Int) -> DecodedVisual? {
        guard let document = PDFDocument(data: data), document.pageCount > 0 else { return nil }
        let totalPages = document.pageCount
        guard pageIndex >= 0, pageIndex < totalPages, let page = document.page(at: pageIndex) else {
            return nil
        }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }

        let targetScale = min(2.0, maxPDFDimension / max(bounds.width, bounds.height))
        let width = max(1, Int(ceil(bounds.width * targetScale)))
        let height = max(1, Int(ceil(bounds.height * targetScale)))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.scaleBy(x: CGFloat(width) / bounds.width, y: CGFloat(height) / bounds.height)
        ctx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
        page.draw(with: .mediaBox, to: ctx)

        guard let cgImage = ctx.makeImage() else { return nil }
        return DecodedVisual(
            image: cgImage,
            pixelWidth: Int(bounds.width.rounded()),
            pixelHeight: Int(bounds.height.rounded()),
            formatLabel: "PDF",
            colorSpaceName: "RGB",
            hasAlpha: false,
            pageCount: totalPages
        )
    }

    // MARK: - SVG (QuickLookThumbnailing — sandboxed, zero WebView leaks)

    private static func decodeSVG(data: Data) async -> DecodedVisual? {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("graph-svg-\(UUID().uuidString)", isDirectory: true)
        let tempFile = tempDir.appendingPathComponent("preview.svg")
        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            try data.write(to: tempFile, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: tempDir)
            return nil
        }
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let request = QLThumbnailGenerator.Request(
            fileAt: tempFile,
            size: CGSize(width: maxSVGDimension, height: maxSVGDimension),
            scale: 2.0,
            representationTypes: .thumbnail
        )
        request.iconMode = false

        do {
            let rep = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            let cgImage = rep.cgImage
            let natural = parseSVGDimensions(data)
            return DecodedVisual(
                image: cgImage,
                pixelWidth: natural?.width ?? cgImage.width,
                pixelHeight: natural?.height ?? cgImage.height,
                formatLabel: "SVG",
                colorSpaceName: "Vector",
                hasAlpha: true,
                pageCount: 1
            )
        } catch {
            return nil
        }
    }

    /// Best-effort parser for SVG `viewBox` or `width`/`height` attributes to display natural vector dimensions.
    static func parseSVGDimensions(_ data: Data) -> (width: Int, height: Int)? {
        let prefix = String(decoding: data.prefix(2048), as: UTF8.self)
        if let vbRange = prefix.range(of: #"viewBox\s*=\s*["']([^"']+)["']"#, options: .regularExpression) {
            let raw = String(prefix[vbRange])
            let nums = raw.components(separatedBy: CharacterSet(charactersIn: " ,\"'="))
                .compactMap(Double.init)
            if nums.count >= 4, nums[2] > 0, nums[3] > 0 {
                return (Int(nums[2].rounded()), Int(nums[3].rounded()))
            }
        }
        return nil
    }

    // MARK: - Pixel Difference

    static func computeDifferenceSync(a: CGImage, b: CGImage) -> PixelDiffResult? {
        let rawW = max(a.width, b.width)
        let rawH = max(a.height, b.height)
        guard rawW > 0, rawH > 0 else { return nil }

        let scale = min(1.0, Double(maxDiffDimension) / Double(max(rawW, rawH)))
        let width = max(1, Int((Double(rawW) * scale).rounded()))
        let height = max(1, Int((Double(rawH) * scale).rounded()))
        let byteCount = width * height * 4
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        func render(_ img: CGImage) -> [UInt8]? {
            var buf = [UInt8](repeating: 0, count: byteCount)
            guard let ctx = CGContext(
                data: &buf,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else { return nil }
            let drawW = CGFloat(img.width) * CGFloat(scale)
            let drawH = CGFloat(img.height) * CGFloat(scale)
            // Top-left align so pixel (0, 0) corresponds to top-left across different canvas sizes.
            ctx.draw(img, in: CGRect(x: 0, y: CGFloat(height) - drawH, width: drawW, height: drawH))
            return buf
        }

        guard let bufA = render(a), let bufB = render(b) else { return nil }

        var out = [UInt8](repeating: 0, count: byteCount)
        var changed = 0
        let total = width * height
        var offset = 0

        for _ in 0..<total {
            let dr = abs(Int(bufA[offset]) - Int(bufB[offset]))
            let dg = abs(Int(bufA[offset + 1]) - Int(bufB[offset + 1]))
            let db = abs(Int(bufA[offset + 2]) - Int(bufB[offset + 2]))
            let da = abs(Int(bufA[offset + 3]) - Int(bufB[offset + 3]))
            let maxDelta = max(max(dr, dg), max(db, da))

            if maxDelta > 2 {
                changed += 1
                // Highlight changed pixels in vivid magenta-rose proportional to intensity.
                let strength = min(255, 140 + (maxDelta * 115) / 255)
                out[offset] = UInt8(strength)
                out[offset + 1] = UInt8(min(255, 36))
                out[offset + 2] = UInt8(min(255, 130 + (maxDelta * 125) / 255))
                out[offset + 3] = 255
            } else {
                // Dim unchanged context so changed regions stand out immediately.
                let lum = (Int(bufB[offset]) * 77 + Int(bufB[offset + 1]) * 150 + Int(bufB[offset + 2]) * 29) >> 8
                let dim = UInt8(lum / 4)
                let alpha = UInt8(Int(bufB[offset + 3]) / 4)
                out[offset] = dim
                out[offset + 1] = dim
                out[offset + 2] = dim
                out[offset + 3] = alpha
            }
            offset += 4
        }

        guard let provider = CGDataProvider(data: Data(out) as CFData),
              let diffImage = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return nil
        }

        return PixelDiffResult(image: diffImage, changedPixels: changed, totalPixels: total)
    }
}
