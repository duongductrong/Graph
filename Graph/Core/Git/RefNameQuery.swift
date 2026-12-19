import Foundation

/// A lowercased substring query. Avoid Foundation's Unicode search for the common
/// case of two ASCII ref names, but preserve canonical equivalence for all other text.
struct RefNameQuery: Sendable {
    private let text: String
    private let ascii: [UInt8]?

    init(_ lowercased: String) {
        text = lowercased
        ascii = lowercased.utf8.allSatisfy { $0 < 128 } ? Array(lowercased.utf8) : nil
    }

    func matches(_ lowercased: String) -> Bool {
        if text.isEmpty { return true }
        guard let ascii else { return lowercased.contains(text) }
        return lowercased.utf8.withContiguousStorageIfAvailable { bytes in
            guard bytes.allSatisfy({ $0 < 128 }) else { return lowercased.contains(text) }
            guard bytes.count >= ascii.count else { return false }
            return ascii.withUnsafeBytes { needle in
                memmem(bytes.baseAddress!, bytes.count, needle.baseAddress!, needle.count) != nil
            }
        } ?? lowercased.contains(text)
    }
}
