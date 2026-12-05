# Graph Architecture

Graph is a native macOS Git client: SwiftUI, deployment target macOS 14, the system `git` CLI run
through `Process` (no sandbox, so it reads any repo with the user's credentials and ssh config).
The Xcode project is generated from `project.yml` by XcodeGen; folders are the source of truth, so
a new file needs no project edit. Run `xcodegen generate` after adding or moving files.

## Folder structure: by feature

```
Graph/
  App/            Entry point: GraphApp (scenes), AppState (recent repos), menu commands
  DesignSystem/   Tokens and surfaces: Palette, Typography, Metrics, Surface
  Components/     Views shared by 2+ features: AvatarView, FileStatusBadge, SideMarker, CanvasText
  Features/
    Repository/   Window shell, RepositoryStore, toolbar, toasts
    Welcome/      First window: recents, open folder, app mark
    Sidebar/      Workspace, branches, worktrees, remotes, tags, stashes
    History/      Commit graph, ref badges, commit inspector
    Changes/      Working copy, staging, commit composer, stash detail
    Diff/         Diff viewer, diff window, file history panel
    Merge/        Three-way conflict resolver
    Settings/     Settings window, one file per pane
    DesignSystem/ Living catalogue (Debug only)
  Core/           No UI. Git, Diff, Merge, Graph layout, AI, Avatars, Licenses, Settings, Models, Formatting
  Resources/      Asset catalog
GraphTests/       Unit and workflow tests (Core + store)
Config/           Info.plist keys merged into the generated one (update feed and key)
scripts/release/  Release tooling, driven by ./release and .github/workflows/release.yml
docs/             DESIGN_SYSTEM.md, ARCHITECTURE.md, RELEASE_GUIDE.md
```

A feature folder holds everything for that screen: its views, its view model or session
(`DiffViewModel`, `MergeResolverModel`) and its private subviews. Look for a feature by what the
user sees, not by what kind of file it is.

## Layers and the dependency rule

```
App  →  Features  →  Components  →  DesignSystem
                 ↘        ↘
                  Core (Foundation only)
```

| Layer | May use | Must not |
|-------|---------|----------|
| `Core/` | Foundation | import SwiftUI/AppKit; know about any view |
| `DesignSystem/` | SwiftUI, `Core/Models` for semantic colours | use `Components/` or `Features/` |
| `Components/` | DesignSystem, `Core/Models` | use `Features/`; own state beyond view state |
| `Features/X` | Components, DesignSystem, Core, `Features/Repository` (the store) | reach into another feature's private views |
| `App/` | everything | hold feature logic |

The Debug-only catalogue (`Features/DesignSystem`) is the one exception to the feature-isolation rule: it renders `RefBadgeView` (History) and `ToastView` (Repository) to show them. Do not take it as precedent.

`Core/` has no UI imports today (verified: every file imports only Foundation), which is what
keeps it unit-testable without a host app. Keep it that way. If two features need the same view,
promote it to `Components/`; if they need the same logic, promote it to `Core/`.

## State

- `RepositoryStore` (`@MainActor @Observable`, in `Features/Repository`) owns one repository: the
  `GitRepository`, refs, commits, status, selection, toast, and every async action. One store per
  repository window; features read from it and call its actions.
- Feature-local state lives in the feature: `DiffViewModel`, `MergeResolverModel`, and `@State`
  in views. It is created by the view that needs it and discarded with it.
- `AppState.shared` is app-wide and small: recent repositories only.
- Git and parsing logic is in `Core/` as pure functions or value types (`DiffParser`,
  `ConflictParser`, `GraphLayout`, `HunkPatch`) so tests do not need a UI.

## Long lists

Lists that grow with the repository (commit graph, changed files, diff rows, reflog) are an `NSTableView`
behind `NSViewRepresentable`: recycled cells drawn with CoreGraphics, row heights that cost O(1)
(a wrapped diff row counts its columns, it lays out no text), and no SwiftUI inside rows. A hosting
view in scrolling content re-runs its view graph on every scroll frame because its window position
changed (hunk action bars alone took ~8 ms a frame), so row controls are AppKit: `GlassBackgroundView`
and `RowControlButton` in `Components/RowControls.swift`.

`ChangesPerfTests` times the changed-file list and the diff, including trackpad-like scrolling
(`smooth8pt` / `30pt` / `90pt` per frame, against the 8.3 ms budget of a 120 Hz display); run it with
`TEST_RUNNER_GRAPH_UI_PERF=1`. `ReflogPerfTests` does the same for the reflog entries and a 5,000-file commit.

## Windows

`GraphApp` declares the scenes: Welcome, Repository (`WindowGroup(for: String.self)`, keyed by
path), Diff (`WindowGroup(for: DiffWindowRequest.self)`), Settings, and in Debug the Design System
window. Menu commands live in `App/` and reach the active repository through
`focusedSceneValue(\.repositoryStore)`.

## Releases and updates

`./release` (local) and `.github/workflows/release.yml` (CI) both call `scripts/release/release.sh`;
see `RELEASE_GUIDE.md`. `project.yml` holds the version, build number, update feed URL and Sparkle
public key, and the tooling writes the same values into the committed pbxproj. In the app,
`App/AppUpdater` wraps Sparkle and is off in Debug builds; `Core/Updates` decides whether a build can
update and which channel it follows.

## Adding a feature

1. Create `Features/<Name>/` with its root view.
2. Put feature-only models next to the view. Put git or parsing logic in `Core/<Area>/` with tests
   in `GraphTests/`.
3. Style with tokens only (`.appFont`, `Radius`, `Palette`, `Spacing`). See `DESIGN_SYSTEM.md`.
4. Add a section to the catalogue if the feature introduces a reusable view.
5. Run `xcodegen generate`, build, run the tests.

## Debug and launch helpers

| Variable | Effect |
|----------|--------|
| `GRAPH_OPEN_REPO=/path` | open a repository at launch |
| `GRAPH_OPEN_DESIGN_SYSTEM=1` | (Debug) open the catalogue at launch |
| `GRAPH_OPEN_SETTINGS=<pane>` | (Debug) open Settings on `general`, `history`, `diff`, `git`, `accounts`, `ai` or `licenses` |

```
open -n Graph.app --env GRAPH_OPEN_REPO=$PWD --env GRAPH_OPEN_DESIGN_SYSTEM=1
```

## Follow-ups

- Extract `Core/` into a local Swift package (as LensForMac does with `LensCore`). It needs
  `public` on every Core type, so it is a separate change.
- Drag-resizable graph columns; open folders from Finder/Dock; push/pull progress output; signing
  with a real team ID.
- Padding is still literal in most views. `Spacing` exists and the catalogue uses it; migrate
  call sites as they are touched.
