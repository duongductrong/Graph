import CryptoKit
import Foundation

/// Classification of a file's binary/visual representation for the diff viewer.
enum BinaryAssetKind: String, Equatable, Sendable {
    /// Raster images natively decodable by ImageIO (PNG, JPEG, WebP, GIF, HEIC, TIFF, BMP, ICO, AVIF, ICNS).
    case rasterImage
    /// Scalable Vector Graphics: both XML text (diffable/stageable as code) and visually renderable.
    case svg
    /// Portable Document Format: multi-page visual diff via PDFKit.
    case pdf
    /// Any other binary file (archives, executables, fonts, media, oversized files).
    case otherBinary

    var supportsVisualDiff: Bool {
        switch self {
        case .rasterImage, .svg, .pdf: true
        case .otherBinary: false
        }
    }

    static let rasterExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "gif", "heic", "heif",
        "tiff", "tif", "bmp", "ico", "avif", "icns",
    ]

    /// True if the first 8,000 bytes contain a NUL byte (matches git's binary heuristic).
    static func isBinaryData(_ data: Data) -> Bool {
        let limit = min(data.count, 8_000)
        guard limit > 0 else { return false }
        return data.prefix(limit).contains(0)
    }

    /// Detects visual/binary kind using extension + magic bytes, returning `nil` for ordinary text files.
    static func detect(
        path: String,
        fallbackPath: String? = nil,
        dataA: Data?,
        dataB: Data?,
        tooLargeA: Bool = false,
        tooLargeB: Bool = false
    ) -> BinaryAssetKind? {
        let ext = Self.normalizedExtension(path) ?? fallbackPath.flatMap(Self.normalizedExtension)

        // Check SVG first: it is valid UTF-8 XML text, not NUL-containing binary.
        if ext == "svg" {
            let binary = (dataA.map(isBinaryData) ?? false) || (dataB.map(isBinaryData) ?? false)
            return binary ? .otherBinary : .svg
        }

        if ext == "pdf" || isPDFMagic(dataA) || isPDFMagic(dataB) {
            return .pdf
        }

        if let ext, rasterExtensions.contains(ext) {
            return .rasterImage
        }

        if isRasterMagic(dataA) || isRasterMagic(dataB) {
            return .rasterImage
        }

        if tooLargeA || tooLargeB {
            return .otherBinary
        }

        if (dataA.map(isBinaryData) ?? false) || (dataB.map(isBinaryData) ?? false) {
            return .otherBinary
        }

        return nil
    }

    static func formatLabel(forExtension ext: String?, kind: BinaryAssetKind) -> String {
        if let ext, !ext.isEmpty { return ext.uppercased() }
        switch kind {
        case .rasterImage: return "Image"
        case .svg: return "SVG"
        case .pdf: return "PDF"
        case .otherBinary: return "Binary"
        }
    }

    private static func normalizedExtension(_ path: String) -> String? {
        let ext = (path as NSString).pathExtension.lowercased()
        return ext.isEmpty ? nil : ext
    }

    private static func isPDFMagic(_ data: Data?) -> Bool {
        guard let data, data.count >= 5 else { return false }
        return data.prefix(5) == Data([0x25, 0x50, 0x44, 0x46, 0x2D]) // "%PDF-"
    }

    private static func isRasterMagic(_ data: Data?) -> Bool {
        guard let data, data.count >= 4 else { return false }
        let bytes = Array(data.prefix(12))
        // PNG: 89 50 4E 47 0D 0A 1A 0A
        if bytes.count >= 8, bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 {
            return true
        }
        // JPEG: FF D8 FF
        if bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
            return true
        }
        // GIF: GIF8
        if bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x38 {
            return true
        }
        // WebP: RIFF....WEBP
        if bytes.count >= 12,
           bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes[8] == 0x57, bytes[9] == 0x45, bytes[10] == 0x42, bytes[11] == 0x50 {
            return true
        }
        return false
    }
}

/// Raw file blob + metadata for one side (A or B) of a diff.
struct BinarySideData: Equatable, Sendable {
    let exists: Bool
    let byteSize: Int64
    let sha256: String?
    let isTooLargeForPreview: Bool
    let data: Data?

    static let missing = BinarySideData(exists: false, byteSize: 0, sha256: nil, isTooLargeForPreview: false, data: nil)

    var shortSHA256: String? {
        sha256.map { String($0.prefix(12)) }
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file)
    }

    static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Returns a copy with `sha256` populated when raw bytes are present and no hash was computed yet.
    func ensuringSHA256() -> BinarySideData {
        guard sha256 == nil, let data else { return self }
        return BinarySideData(
            exists: exists,
            byteSize: byteSize,
            sha256: Self.sha256Hex(of: data),
            isTooLargeForPreview: isTooLargeForPreview,
            data: data
        )
    }
}

/// Binary / visual comparison payload produced by `DiffLoader` in `Core/`.
struct BinaryDiffPayload: Equatable, Sendable {
    /// Safety cap for loading raw bytes into memory for visual preview (25 MB).
    static let defaultMaxPreviewBytes: Int64 = 25 * 1024 * 1024

    let kind: BinaryAssetKind
    let fileExtension: String
    let a: BinarySideData
    let b: BinarySideData

    var isIdentical: Bool {
        guard a.exists == b.exists else { return false }
        if !a.exists { return true }
        if let sa = a.sha256, let sb = b.sha256 { return sa == sb }
        return false
    }

    var sizeDelta: Int64 { b.byteSize - a.byteSize }

    var formatLabel: String {
        BinaryAssetKind.formatLabel(forExtension: fileExtension.isEmpty ? nil : fileExtension, kind: kind)
    }

    var formattedDelta: String? {
        guard a.exists && b.exists, sizeDelta != 0 else { return nil }
        let sign = sizeDelta > 0 ? "+" : "−"
        let absSize = ByteCountFormatter.string(fromByteCount: abs(sizeDelta), countStyle: .file)
        if a.byteSize > 0 {
            let pct = (Double(abs(sizeDelta)) / Double(a.byteSize)) * 100.0
            return String(format: "%@%@ (%@%.1f%%)", sign, absSize, sign, pct)
        }
        return "\(sign)\(absSize)"
    }

    var statusLabel: String {
        if !a.exists && b.exists { return "Added" }
        if a.exists && !b.exists { return "Deleted" }
        return isIdentical ? "Identical" : "Modified"
    }
}
