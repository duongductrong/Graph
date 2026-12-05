import Darwin
import Foundation

// Bundled `graph` CLI helper living at `Graph.app/Contents/SharedSupport/graph`.
// Forwards `graph quick [path]`, `graph commit [path]`, and `graph open [path]` to Graph via `graph://` URLs.

private func enclosingAppBundleURL() -> URL? {
    guard let arg0 = CommandLine.arguments.first else { return nil }
    let resolvedPath: String
    if let real = realpath(arg0, nil) {
        defer { free(real) }
        resolvedPath = String(cString: real)
    } else {
        resolvedPath = URL(fileURLWithPath: arg0).standardizedFileURL.path
    }

    var cursor = URL(fileURLWithPath: resolvedPath)
    for _ in 0..<6 {
        cursor = cursor.deletingLastPathComponent()
        if cursor.pathExtension == "app" {
            return cursor
        }
    }
    return nil
}

private func appVersion(bundleURL: URL?) -> String {
    if let bundleURL,
       let plist = NSDictionary(contentsOf: bundleURL.appendingPathComponent("Contents/Info.plist")),
       let version = plist["CFBundleShortVersionString"] as? String {
        return version
    }
    return "1.0.0"
}

private func openDeepLink(_ url: URL, background: Bool, appBundleURL: URL?) -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    var args: [String] = []
    if background { args.append("-g") }
    if let appBundleURL {
        args += ["-a", appBundleURL.path]
    }
    args.append(url.absoluteString)
    process.arguments = args

    do {
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    } catch {
        fputs("graph: failed to launch Graph: \(error.localizedDescription)\n", stderr)
        return 1
    }
}

let parsed = GraphCLIParser.parse(
    arguments: Array(CommandLine.arguments.dropFirst()),
    currentDirectory: FileManager.default.currentDirectoryPath
)

switch parsed {
case .success(.help):
    print(GraphCLIParser.usageText)
    exit(0)
case .success(.version):
    print("graph \(appVersion(bundleURL: enclosingAppBundleURL()))")
    exit(0)
case .success(.quickCommit(let path)):
    let url = GraphDeepLink.quickCommitURL(for: path)
    exit(openDeepLink(url, background: true, appBundleURL: enclosingAppBundleURL()))
case .success(.openRepo(let path)):
    let url = GraphDeepLink.openRepoURL(for: path)
    exit(openDeepLink(url, background: false, appBundleURL: enclosingAppBundleURL()))
case .failure(let error):
    fputs("graph: \(error.localizedDescription)\n", stderr)
    exit(1)
}
