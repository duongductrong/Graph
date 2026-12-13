import Darwin
import Foundation

// What the app and the `graph-askpass` helper share. This file is compiled into both.

enum AskpassWire {
    static let helperName = "graph-askpass"
    static let socketVariable = "GRAPH_ASKPASS_SOCKET"
    static let tokenVariable = "GRAPH_ASKPASS_TOKEN"
    static let operationVariable = "GRAPH_ASKPASS_OPERATION"

    struct Request: Codable {
        let token: String
        let operation: String
        let prompt: String
        /// ssh's `SSH_ASKPASS_PROMPT`: "confirm", "none", or nil for a question with a typed answer.
        let kind: String?
        let directory: String
    }

    struct Reply: Codable {
        /// Nil: no answer, so the helper fails and git or ssh gives up.
        let answer: String?
    }

    /// Calls `body` with the socket address of `path`; nil when the path doesn't fit (104 bytes).
    static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    static func makeSocket() -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1
        if fd >= 0 { setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) }
        return fd
    }

    /// One message per line. Nil when the peer closed first or sent more than a prompt could be.
    /// Buffered because the askpass protocol is strictly half-duplex (one request line, then wait for reply).
    static func readLine(from fd: Int32) -> Data? {
        let maxBytes = 65_536
        var line = Data()
        var chunk = [UInt8](repeating: 0, count: 4_096)
        while line.count <= maxBytes {
            let n = chunk.withUnsafeMutableBytes { buf in
                read(fd, buf.baseAddress!, buf.count)
            }
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return nil }
            let slice = chunk[0..<n]
            if let nlIndex = slice.firstIndex(of: UInt8(ascii: "\n")) {
                let prefixCount = nlIndex - slice.startIndex
                guard line.count + prefixCount < maxBytes else { return nil }
                line.append(contentsOf: slice[slice.startIndex..<nlIndex])
                return line
            }
            guard line.count + n < maxBytes else { return nil }
            line.append(contentsOf: slice)
        }
        return nil
    }

    @discardableResult
    static func writeLine<T: Encodable>(_ value: T, to fd: Int32) -> Bool {
        guard var data = try? JSONEncoder().encode(value) else { return false }
        data.append(UInt8(ascii: "\n"))
        return data.withUnsafeBytes { buffer in
            var sent = 0
            while sent < buffer.count {
                let n = write(fd, buffer.baseAddress! + sent, buffer.count - sent)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { return false }
                sent += n
            }
            return true
        }
    }
}
