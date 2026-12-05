import Foundation

/// Installs or removes the `graph` command-line symlink pointing to the CLI binary bundled inside `Graph.app`.
struct CLIInstaller: Sendable {
    enum Status: Equatable, Sendable {
        case unavailable
        case notInstalled
        case installed(path: String)
        case installedElsewhere(path: String, pointsTo: String?)
    }

    enum InstallError: LocalizedError {
        case bundledBinaryMissing
        case existingRegularFile(String)
        case permissionDenied(targetPath: String, sourcePath: String)
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .bundledBinaryMissing:
                return "The bundled `graph` CLI binary wasn’t found inside Graph.app."
            case .existingRegularFile(let path):
                return "A non-symlink file already exists at \(path). Remove or rename it first."
            case .permissionDenied(let target, let source):
                return "Couldn’t write to \(target). Run in Terminal: sudo ln -sf \"\(source)\" \"\(target)\""
            case .failed(let message):
                return message
            }
        }
    }

    let bundledBinaryURL: URL?
    let searchPaths: [String]

    init(
        bundledBinaryURL: URL? = CLIInstaller.defaultBundledBinaryURL(),
        searchPaths: [String] = CLIInstaller.defaultSearchPaths()
    ) {
        self.bundledBinaryURL = bundledBinaryURL
        self.searchPaths = searchPaths
    }

    static func defaultBundledBinaryURL(bundle: Bundle = .main) -> URL? {
        guard let shared = bundle.sharedSupportURL else { return nil }
        let candidate = shared.appendingPathComponent("graph-cli")
        return FileManager.default.isExecutableFile(atPath: candidate.path) ? candidate : nil
    }

    static func defaultSearchPaths() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "/usr/local/bin/graph",
            "\(home)/.local/bin/graph"
        ]
    }

    func status() -> Status {
        guard let source = bundledBinaryURL, FileManager.default.fileExists(atPath: source.path) else {
            return .unavailable
        }
        let canonicalSource = canonicalPath(source.path)
        let fm = FileManager.default

        var fallbackMismatch: Status?
        for linkPath in searchPaths {
            guard fm.fileExists(atPath: linkPath) || isSymlink(atPath: linkPath) else { continue }
            if let dest = try? fm.destinationOfSymbolicLink(atPath: linkPath) {
                let resolvedDest = resolveSymlinkDestination(dest, relativeTo: linkPath)
                if canonicalPath(resolvedDest) == canonicalSource {
                    return .installed(path: linkPath)
                }
                if fallbackMismatch == nil {
                    fallbackMismatch = .installedElsewhere(path: linkPath, pointsTo: resolvedDest)
                }
            } else if fallbackMismatch == nil {
                fallbackMismatch = .installedElsewhere(path: linkPath, pointsTo: nil)
            }
        }
        return fallbackMismatch ?? .notInstalled
    }

    /// Creates a symlink to the bundled `graph` binary, trying `searchPaths` in order
    /// (e.g. `/usr/local/bin/graph`, then `~/.local/bin/graph` if `/usr/local/bin` isn't writable).
    @discardableResult
    func install() throws -> String {
        guard let source = bundledBinaryURL, FileManager.default.fileExists(atPath: source.path) else {
            throw InstallError.bundledBinaryMissing
        }
        let fm = FileManager.default
        var lastPermissionTarget: String?

        for linkPath in searchPaths {
            let dir = (linkPath as NSString).deletingLastPathComponent
            do {
                if !fm.fileExists(atPath: dir) {
                    try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
                }
                if isSymlink(atPath: linkPath) {
                    try fm.removeItem(atPath: linkPath)
                } else if fm.fileExists(atPath: linkPath) {
                    throw InstallError.existingRegularFile(linkPath)
                }
                try fm.createSymbolicLink(atPath: linkPath, withDestinationPath: source.path)
                return linkPath
            } catch let error as InstallError {
                throw error
            } catch {
                let nsErr = error as NSError
                if nsErr.domain == NSCocoaErrorDomain && (nsErr.code == NSFileWriteNoPermissionError || nsErr.code == NSFileReadNoPermissionError)
                    || nsErr.domain == NSPOSIXErrorDomain && nsErr.code == Int(EACCES) {
                    lastPermissionTarget = linkPath
                    continue
                }
                throw InstallError.failed(error.localizedDescription)
            }
        }

        if let target = lastPermissionTarget {
            throw InstallError.permissionDenied(targetPath: target, sourcePath: source.path)
        }
        throw InstallError.failed("No writable install path available.")
    }

    /// Removes the installed `graph` symlink if it exists and is a symbolic link.
    func uninstall() throws {
        let fm = FileManager.default
        for linkPath in searchPaths where isSymlink(atPath: linkPath) {
            try fm.removeItem(atPath: linkPath)
        }
    }

    private func isSymlink(atPath path: String) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let type = attrs[.type] as? FileAttributeType else { return false }
        return type == .typeSymbolicLink
    }

    private func resolveSymlinkDestination(_ dest: String, relativeTo linkPath: String) -> String {
        if dest.hasPrefix("/") { return dest }
        let dir = (linkPath as NSString).deletingLastPathComponent
        return URL(fileURLWithPath: dir).appendingPathComponent(dest).standardizedFileURL.path
    }

    private func canonicalPath(_ path: String) -> String {
        if let resolved = realpath(path, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        return URL(fileURLWithPath: path).standardizedFileURL.path
    }
}
