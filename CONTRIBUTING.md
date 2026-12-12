# Contributing to Graph

Graph is a native macOS Git client licensed under BSD-3-Clause. Issues, bug reports and focused pull requests are welcome.

## Set up

- macOS 14 or later, Xcode 26 for the current project assets, and XcodeGen.
- Clone `https://github.com/duongductrong/Graph.git` and run `xcodegen generate`.
- Build: `xcodebuild build -project Graph.xcodeproj -scheme Graph -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO`.
- Test: `xcodebuild test -project Graph.xcodeproj -scheme Graph -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO`.
- Release-tool tests: `./release test`. Website: `cd www && bun install --frozen-lockfile && bun run build && bun run typecheck` (the build generates TanStack's route types before typechecking).

The app uses the system `git` and local AI CLIs. No account, license key, or sibling package checkout is needed. See `docs/ARCHITECTURE.md` for the feature-first layout and `docs/DESIGN_SYSTEM.md` for UI conventions.

## Pull requests

1. Open an issue for a substantial change so the scope is clear.
2. Keep a PR focused. Add tests for behavior changes and update affected docs.
3. Run the relevant checks above. CI builds and tests from a clean checkout.
4. Preserve third-party license notices in `Graph/Core/Licenses/`, `Vendor/` and `docs/THIRD_PARTY_LICENSES.md` when adding dependencies.

For security issues, contact the maintainer privately via their GitHub profile before opening a public issue.
