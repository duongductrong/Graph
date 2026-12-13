import Darwin
import Foundation
import MachO

// Bundled `graph` CLI helper living at `Graph.app/Contents/SharedSupport/graph`.
// Forwards `graph quick [path]`, `graph commit [path]`, and `graph open [path]` to Graph via `graph://` URLs.

private func currentExecutablePath() -> String? {
    var size: UInt32 = 0
    _ = _NSGetExecutablePath(nil, &size)
    if size > 0 {
        var buffer = [CChar](repeating: 0, count: Int(size))
        if _NSGetExecutablePath(&buffer, &size) == 0 {
            return String(cString: buffer)
        }
    }
    return CommandLine.arguments.first
}

private func enclosingAppBundleURL() -> URL? {
    guard let exe = currentExecutablePath() else { return nil }
    return GraphCLIParser.enclosingAppBundleURL(executablePath: exe)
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
