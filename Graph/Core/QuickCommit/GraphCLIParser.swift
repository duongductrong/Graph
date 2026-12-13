import Foundation

/// Parsed command for the bundled `graph` CLI tool.
/// Lives in `Core/` (Foundation-only) so both `graph-cli` and `GraphTests` share the exact parser.
enum GraphCLICommand: Equatable, Sendable {
    case quickCommit(path: URL)
    case openRepo(path: URL)
    case help
    case version
}

enum GraphCLIError: LocalizedError, Equatable, Sendable {
    case unknownCommand(String)
    case pathNotFound(String)
    case notADirectory(String)

    var errorDescription: String? {
        switch self {
        case .unknownCommand(let token):
            return "Unknown command or path: \(token). Run `graph --help` for usage."
        case .pathNotFound(let path):
            return "Path does not exist: \(path)"
        case .notADirectory(let path):
            return "Not a directory: \(path)"
        }
    }
}

enum GraphCLIParser {
    static let usageText = """
    Graph — Native macOS Git client CLI

    Usage:
      graph quick [path]     Open Quick Commit floating panel (default: current directory)
      graph commit [path]    Alias for `graph quick`
      graph open [path]      Open repository in the main Graph window
      graph [path]           Open repository in the main Graph window (default: current directory)
      graph --version        Print version
      graph --help           Show this help
    """

    static func parse(
        arguments: [String],
        currentDirectory: String,
        fileExists: (String) -> (exists: Bool, isDir: Bool) = defaultFileExists
    ) -> Result<GraphCLICommand, GraphCLIError> {
        guard let first = arguments.first else {
            return resolveDirectory(".", currentDirectory: currentDirectory, fileExists: fileExists)
                .map { .openRepo(path: $0) }
        }

        switch first {
        case "-h", "--help", "help":
            return .success(.help)
        case "-v", "--version", "version":
            return .success(.version)
        case "quick", "commit", "qc":
            let rawPath = arguments.dropFirst().first ?? "."
            return resolveDirectory(rawPath, currentDirectory: currentDirectory, fileExists: fileExists)
                .map { .quickCommit(path: $0) }
        case "open":
            let rawPath = arguments.dropFirst().first ?? "."
            return resolveDirectory(rawPath, currentDirectory: currentDirectory, fileExists: fileExists)
                .map { .openRepo(path: $0) }
        default:
            if first.hasPrefix("-") {
                return .failure(.unknownCommand(first))
            }
            // Treat positional argument as a path if it exists (or clearly looks like a path).
            let resolved = resolveDirectory(first, currentDirectory: currentDirectory, fileExists: fileExists)
            switch resolved {
            case .success(let url):
                return .success(.openRepo(path: url))
            case .failure(let err):
                if first.contains("/") || first == "." || first == ".." || first.hasPrefix("~") {
                    return .failure(err)
                }
                return .failure(.unknownCommand(first))
            }
        }
    }

    static func resolveDirectory(
        _ rawPath: String,
        currentDirectory: String,
        fileExists: (String) -> (exists: Bool, isDir: Bool) = defaultFileExists
    ) -> Result<URL, GraphCLIError> {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let expanded = (trimmed as NSString).expandingTildeInPath
        let url: URL
        if expanded.hasPrefix("/") {
            url = URL(fileURLWithPath: expanded).standardizedFileURL
        } else {
            let base = URL(fileURLWithPath: currentDirectory, isDirectory: true)
            let combined = base.appendingPathComponent(expanded).standardizedFileURL
            url = URL(fileURLWithPath: combined.path).standardizedFileURL
        }

        let probe = fileExists(url.path)
        guard probe.exists else { return .failure(.pathNotFound(url.path)) }
        guard probe.isDir else { return .failure(.notADirectory(url.path)) }
        return .success(url)
    }

    static func defaultFileExists(_ path: String) -> (exists: Bool, isDir: Bool) {
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        return (exists, isDir.boolValue)
    }

    static func defaultRealpath(_ path: String) -> String? {
        guard let raw = realpath(path, nil) else { return nil }
        defer { free(raw) }
        return String(cString: raw)
    }

    /// Resolves the enclosing `.app` bundle for the `graph` CLI binary (e.g. when invoked through a `/usr/local/bin/graph` symlink).
    static func enclosingAppBundleURL(
        executablePath: String,
        currentDirectory: String = FileManager.default.currentDirectoryPath,
        realpathResolver: (String) -> String? = defaultRealpath
    ) -> URL? {
        let trimmed = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate: String
        if trimmed.hasPrefix("/") {
            candidate = trimmed
        } else if trimmed.contains("/") {
            candidate = URL(fileURLWithPath: currentDirectory, isDirectory: true)
                .appendingPathComponent(trimmed).standardizedFileURL.path
        } else {
            candidate = trimmed
        }
        let resolvedPath = realpathResolver(candidate) ?? URL(fileURLWithPath: candidate).standardizedFileURL.path
        var cursor = URL(fileURLWithPath: resolvedPath)
        while cursor.path != "/" && !cursor.path.isEmpty {
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
            if cursor.pathExtension.lowercased() == "app" {
                return cursor
            }
        }
        return nil
    }
}
