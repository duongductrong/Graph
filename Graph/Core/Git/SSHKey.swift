import Foundation

/// A private key in `~/.ssh`, and the repository setting that makes git use it (`core.sshCommand`).
struct SSHKey: Identifiable, Hashable, Sendable {
    var id: String { path }
    let path: String
    var comment: String? = nil
    var name: String { (path as NSString).lastPathComponent }

    static var defaultDirectory: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh") }

    /// Files that start like a private key. Only the first line of each is inspected.
    static func discover(in directory: URL = defaultDirectory) -> [SSHKey] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.sorted().compactMap { name in
            guard !name.hasSuffix(".pub") else { return nil }
            let url = directory.appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue,
                  let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            let head = String(decoding: (try? handle.read(upToCount: 64)) ?? Data(), as: UTF8.self)
            guard head.hasPrefix("-----BEGIN"), head.contains("PRIVATE KEY") else { return nil }
            // `<type> <base64> <comment>`
            let fields = (try? String(contentsOfFile: url.path + ".pub", encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: " ", maxSplits: 2)
            return SSHKey(path: url.path, comment: fields.flatMap { $0.count == 3 ? String($0[2]) : nil })
        }
    }

    private static let commandPrefix = "ssh -i "
    private static let commandSuffix = " -o IdentitiesOnly=yes"

    /// `text` as one shell word.
    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// git runs `core.sshCommand` through a shell, so the path is single-quoted.
    static func command(for keyPath: String) -> String { commandPrefix + quoted(keyPath) + commandSuffix }

    /// The key path of a command written by `command(for:)`; nil for anything hand-written.
    static func keyPath(fromCommand command: String) -> String? {
        guard command.hasPrefix(commandPrefix + "'"), command.hasSuffix("'" + commandSuffix) else { return nil }
        let quoted = command.dropFirst(commandPrefix.count + 1).dropLast(commandSuffix.count + 1)
        let path = quoted.replacingOccurrences(of: "'\\''", with: "'")
        return self.command(for: path) == command ? path : nil
    }
}

/// Which key a repository uses.
enum SSHKeyChoice: Hashable, Sendable {
    /// No repository setting: ssh config, the agent and the default key names decide.
    case automatic
    case key(String)
    /// A hand-written `core.sshCommand`, kept as it is until another choice is made.
    case custom(String)

    init(localCommand: String?) {
        guard let command = localCommand, !command.isEmpty else { self = .automatic; return }
        if let path = SSHKey.keyPath(fromCommand: command) { self = .key(path) } else { self = .custom(command) }
    }
}
