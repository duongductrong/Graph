import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Graph

final class ImageDiffTests: XCTestCase {
    // MARK: - Helpers

    private func makePNG(width: Int, height: Int, fill: (CGFloat, CGFloat, CGFloat),
                         overlayRect: CGRect? = nil, overlayFill: (CGFloat, CGFloat, CGFloat)? = nil) throws -> Data {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "ImageDiffTests", code: 1)
        }
        ctx.setFillColor(red: fill.0, green: fill.1, blue: fill.2, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let rect = overlayRect, let ov = overlayFill {
            ctx.setFillColor(red: ov.0, green: ov.1, blue: ov.2, alpha: 1)
            ctx.fill(rect)
        }
        let cgImage = try XCTUnwrap(ctx.makeImage())
        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return data as Data
    }

    private func makePDF(pages: Int) throws -> Data {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var box = CGRect(x: 0, y: 0, width: 200, height: 100)
        let ctx = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        for i in 0..<pages {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(red: CGFloat(i) * 0.3, green: 0.4, blue: 0.8, alpha: 1)
            ctx.fill(CGRect(x: 10, y: 10, width: 180, height: 80))
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    // MARK: - Asset detection

    func testBinaryAssetKindDetectionByExtensionAndMagicBytes() {
        // Raster by extension
        XCTAssertEqual(BinaryAssetKind.detect(path: "icon.png", dataA: nil, dataB: Data([1, 2, 3])), .rasterImage)
        XCTAssertEqual(BinaryAssetKind.detect(path: "photo.WEBP", dataA: nil, dataB: Data([1, 2, 3])), .rasterImage)

        // Raster by magic bytes (no extension)
        let webpHeader = Data([0x52, 0x49, 0x46, 0x46, 0x00, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50])
        XCTAssertEqual(BinaryAssetKind.detect(path: "asset", dataA: nil, dataB: webpHeader), .rasterImage)

        // PDF by extension and magic bytes
        XCTAssertEqual(BinaryAssetKind.detect(path: "spec.pdf", dataA: nil, dataB: Data("%PDF-1.7".utf8)), .pdf)
        XCTAssertEqual(BinaryAssetKind.detect(path: "blob", dataA: nil, dataB: Data("%PDF-1.4\n".utf8)), .pdf)

        // SVG text vs compressed binary
        let svgXML = Data("<svg viewBox=\"0 0 24 24\"></svg>".utf8)
        XCTAssertEqual(BinaryAssetKind.detect(path: "logo.svg", dataA: nil, dataB: svgXML), .svg)
        XCTAssertEqual(BinaryAssetKind.detect(path: "bad.svg", dataA: nil, dataB: Data([0x00, 0x01, 0x02])), .otherBinary)

        // Generic binary vs plain UTF-8 text
        XCTAssertEqual(BinaryAssetKind.detect(path: "archive.bin", dataA: nil, dataB: Data([0x50, 0x4B, 0x00, 0x04])), .otherBinary)
        XCTAssertNil(BinaryAssetKind.detect(path: "README.md", dataA: Data("hello".utf8), dataB: Data("world".utf8)))
    }

    // MARK: - Git blob & DiffLoader integration

    func testFileBlobCapAndDiffLoaderForPNGSVGAndPDF() async throws {
        let t = try await TempRepo(initialFiles: ["readme.txt": "hi\n"])
        let pngA = try makePNG(width: 32, height: 32, fill: (1, 0, 0))
        let pngB = try makePNG(width: 32, height: 32, fill: (1, 0, 0), overlayRect: CGRect(x: 0, y: 0, width: 16, height: 16), overlayFill: (0, 0, 1))
        let pdfData = try makePDF(pages: 2)
        let svgA = "<svg viewBox=\"0 0 100 50\"><rect width=\"100\" height=\"50\" fill=\"red\"/></svg>\n"
        let svgB = "<svg viewBox=\"0 0 100 50\"><rect width=\"100\" height=\"50\" fill=\"blue\"/></svg>\n"

        try pngA.write(to: t.dir.appendingPathComponent("img.png"))
        try pdfData.write(to: t.dir.appendingPathComponent("doc.pdf"))
        try t.write("icon.svg", svgA)
        try await t.commitAll("add visual assets")
        let rawBase = try await t.repo.headSHA()
        let baseSHA = try XCTUnwrap(rawBase)

        // Modify PNG and SVG in working tree.
        try pngB.write(to: t.dir.appendingPathComponent("img.png"))
        try t.write("icon.svg", svgB)

        // Size cap skips loading data while keeping accurate byteSize.
        let capped = try await t.repo.fileBlob(path: "img.png", revision: baseSHA, maxBytes: 10)
        XCTAssertTrue(capped.exists)
        XCTAssertTrue(capped.isTooLargeForPreview)
        XCTAssertNil(capped.data)
        XCTAssertEqual(capped.byteSize, Int64(pngA.count))

        // DiffLoader returns `.binary(.rasterImage)` for PNG with exact raw bytes.
        let pngResult = await DiffLoader.load(
            repo: t.repo,
            a: DiffSide(revision: .commit(baseSHA), path: "img.png"),
            b: DiffSide(revision: .workingTree, path: "img.png"),
            ignoreWhitespace: false
        )
        guard case .binary(let pngPayload) = pngResult else {
            return XCTFail("Expected .binary for PNG")
        }
        XCTAssertEqual(pngPayload.kind, .rasterImage)
        XCTAssertFalse(pngPayload.isIdentical)
        XCTAssertEqual(pngPayload.a.data, pngA)
        XCTAssertEqual(pngPayload.b.data, pngB)

        // DiffLoader returns `.svg` with BOTH text DiffDocument and BinaryDiffPayload.
        let svgResult = await DiffLoader.load(
            repo: t.repo,
            a: DiffSide(revision: .commit(baseSHA), path: "icon.svg"),
            b: DiffSide(revision: .workingTree, path: "icon.svg"),
            ignoreWhitespace: false
        )
        guard case .svg(let svgDoc, _, _, let svgPayload) = svgResult else {
            return XCTFail("Expected .svg for SVG file")
        }
        XCTAssertEqual(svgPayload.kind, .svg)
        XCTAssertFalse(svgDoc.isIdentical)
        XCTAssertFalse(svgPayload.isIdentical)

        // DiffLoader returns `.binary(.pdf)` for PDF.
        let pdfResult = await DiffLoader.load(
            repo: t.repo,
            a: DiffSide(revision: .empty, path: "doc.pdf"),
            b: DiffSide(revision: .commit(baseSHA), path: "doc.pdf"),
            ignoreWhitespace: false
        )
        guard case .binary(let pdfPayload) = pdfResult else {
            return XCTFail("Expected .binary for PDF")
        }
        XCTAssertEqual(pdfPayload.kind, .pdf)
        XCTAssertFalse(pdfPayload.a.exists)
        XCTAssertTrue(pdfPayload.b.exists)
    }

    // MARK: - Decoding & Pixel Difference

    func testRasterDecodeAndPixelDifferenceAccuracy() async throws {
        let pngA = try makePNG(width: 64, height: 64, fill: (1, 0, 0))
        let pngB = try makePNG(width: 64, height: 64, fill: (1, 0, 0),
                               overlayRect: CGRect(x: 0, y: 0, width: 16, height: 16),
                               overlayFill: (0, 0, 1))

        let sideA = BinarySideData(exists: true, byteSize: Int64(pngA.count), sha256: BinarySideData.sha256Hex(of: pngA), isTooLargeForPreview: false, data: pngA)
        let sideB = BinarySideData(exists: true, byteSize: Int64(pngB.count), sha256: BinarySideData.sha256Hex(of: pngB), isTooLargeForPreview: false, data: pngB)

        let rawDecodedA = await ImageDiffDecoder.decode(side: sideA, kind: .rasterImage, formatLabel: "PNG")
        let rawDecodedB = await ImageDiffDecoder.decode(side: sideB, kind: .rasterImage, formatLabel: "PNG")
        let decodedA = try XCTUnwrap(rawDecodedA)
        let decodedB = try XCTUnwrap(rawDecodedB)
        XCTAssertEqual(decodedA.pixelWidth, 64)
        XCTAssertEqual(decodedA.pixelHeight, 64)

        let rawSameDiff = await ImageDiffDecoder.computeDifference(a: decodedA.image, b: decodedA.image)
        let sameDiff = try XCTUnwrap(rawSameDiff)
        XCTAssertEqual(sameDiff.changedPixels, 0)
        XCTAssertEqual(sameDiff.changedPercentage, 0, accuracy: 0.0001)

        let rawDiff = await ImageDiffDecoder.computeDifference(a: decodedA.image, b: decodedB.image)
        let diff = try XCTUnwrap(rawDiff)
        // 16*16 / (64*64) = 256 / 4096 = 6.25%
        XCTAssertEqual(diff.changedPixels, 256)
        XCTAssertEqual(diff.changedPercentage, 6.25, accuracy: 0.01)
    }

    func testPDFMultiPageDecodeAndSVGDimensions() async throws {
        let pdfData = try makePDF(pages: 2)
        let side = BinarySideData(exists: true, byteSize: Int64(pdfData.count), sha256: BinarySideData.sha256Hex(of: pdfData), isTooLargeForPreview: false, data: pdfData)

        let rawPage0 = await ImageDiffDecoder.decode(side: side, kind: .pdf, formatLabel: "PDF", pageIndex: 0)
        let rawPage1 = await ImageDiffDecoder.decode(side: side, kind: .pdf, formatLabel: "PDF", pageIndex: 1)
        let page0 = try XCTUnwrap(rawPage0)
        let page1 = try XCTUnwrap(rawPage1)
        let outOfRange = await ImageDiffDecoder.decode(side: side, kind: .pdf, formatLabel: "PDF", pageIndex: 2)

        XCTAssertEqual(page0.pageCount, 2)
        XCTAssertEqual(page1.pageCount, 2)
        XCTAssertEqual(page0.pixelWidth, 200)
        XCTAssertEqual(page0.pixelHeight, 100)
        XCTAssertNil(outOfRange)

        let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 320 180\"></svg>".utf8)
        let dims = ImageDiffDecoder.parseSVGDimensions(svg)
        XCTAssertEqual(dims?.width, 320)
        XCTAssertEqual(dims?.height, 180)
    }
}
