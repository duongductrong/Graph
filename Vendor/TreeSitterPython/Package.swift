// swift-tools-version:5.3
// Vendored from https://github.com/tree-sitter/tree-sitter-python (v0.25.0, MIT).
// Upstream's manifest probes for src/scanner.c relative to the working directory, which fails under Xcode
// and leaves the external scanner uncompiled (link error), so the sources are listed explicitly here.
import PackageDescription

let package = Package(
    name: "TreeSitterPython",
    products: [
        .library(name: "TreeSitterPython", targets: ["TreeSitterPython"]),
    ],
    targets: [
        .target(
            name: "TreeSitterPython",
            path: ".",
            sources: ["src/parser.c", "src/scanner.c"],
            resources: [.copy("queries")],
            publicHeadersPath: "bindings/swift",
            cSettings: [.headerSearchPath("src")]
        ),
    ],
    cLanguageStandard: .c11
)
