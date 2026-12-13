import { createServerFn } from '@tanstack/react-start'

const RELEASES_URL = 'https://github.com/duongductrong/Graph/releases'
export const LATEST_RELEASE_URL = `${RELEASES_URL}/latest`
const APPCAST_URL = 'https://raw.githubusercontent.com/duongductrong/Graph/updates/appcast.xml'

export interface ReleaseMeta {
  version: string
  build: string
  minMacOS: string
  downloadUrl: string | null
  copyright: string
  changelogEntries: Array<{
    version: string
    date: string
    title: string
    items: string[]
  }>
}

const FALLBACK_META: ReleaseMeta = {
  version: '1.0.0',
  build: '1',
  minMacOS: 'macOS 14+',
  downloadUrl: null,
  copyright: '© 2026 Trong Duong',
  changelogEntries: [
    {
      version: '1.0.0',
      date: '2026-12',
      title: 'Initial release',
      items: [
        'Virtualized 120 Hz commit graph rendered with AppKit and CoreGraphics inside an 8.3 ms frame budget, plus full-history commit search across message, author, SHA, path, dates, and pickaxe (-S/-G) modes.',
        'Side-by-side, Blocks, and Unified diff viewer with word-level LCS highlights, curved connector ribbons, find-in-diff, region-aware cursors, Tree-sitter syntax highlighting, and visual binary image diff.',
        'Standalone multi-file Compare window (two-dot and merge-base three-dot diffs, ⌘-click two commits) and inline blame gutters with hover popovers and prior-commit navigation.',
        'Inline file, hunk, and individual line staging, unstaging, and discard/delete (⌘⌫) with zero layout shift, plus a scoped Stash sheet and visual Interactive Rebase (pick, reword, squash, fixup, drop).',
        'Visual three-way merge conflict resolver (Ours / Result / Theirs) with Base comparison and one-click resolution.',
        'Virtualized Reflog & Recovery view with 500-row paging, action filters, dangling/unreachable commit detection, branch restore, and one-click undo for destructive Git operations.',
        'Submodule management with direct and nested discovery, sidebar browsing and tab opening, add/edit/update/sync actions, recursive clone, and dedicated gitlink diff comparison cards.',
        'Local AI commit agents (Claude Code, Codex, Gemini CLI, OpenCode, or custom CLI), floating Quick Commit panel with split commit groups, menu bar companion, global shortcut, and bundled graph CLI (graph quick, graph commit, graph open).',
        'Zero-sandbox system Git execution with FSEvents live watching, silent background auto-fetch with ahead/behind counts, bundled graph-askpass authentication, Git worktrees, Quick Launch for 30+ apps, and Sparkle in-app updates.',
      ],
    },
  ],
}

type PublishedRelease = Pick<ReleaseMeta, 'version' | 'build' | 'minMacOS'> & {
  downloadUrl: string
}
let cachedRelease: PublishedRelease | null = null
let refreshAfter = 0

function stableRelease(appcast: string): PublishedRelease | null {
  // The release tooling writes items newest first, with a channel tag on beta builds.
  const feed = appcast.replace(/<!\[CDATA\[[\s\S]*?\]\]>|<!--[\s\S]*?-->/g, '')
  for (const [, item] of feed.matchAll(/<item>([\s\S]*?)<\/item>/g)) {
    if (item.includes('<sparkle:channel>')) continue

    const version = item.match(/<sparkle:shortVersionString>\s*(\d+\.\d+\.\d+)\s*<\/sparkle:shortVersionString>/)?.[1]
    const build = item.match(/<sparkle:version>\s*(\d+)\s*<\/sparkle:version>/)?.[1]
    const macOS = item.match(/<sparkle:minimumSystemVersion>\s*(\d+(?:\.\d+)*)\s*<\/sparkle:minimumSystemVersion>/)?.[1]
    const downloadUrl = item.match(/<enclosure\b[^>]*\surl="([^"]+)"/)?.[1]
    if (!version || !build || !macOS || downloadUrl !== `${RELEASES_URL}/download/v${version}/Graph-${version}.dmg`) continue

    return { version, build, minMacOS: `macOS ${macOS.replace(/(?:\.0)+$/, '')}+`, downloadUrl }
  }
  return null
}

async function latestPublishedRelease(): Promise<PublishedRelease | null> {
  if (Date.now() < refreshAfter) return cachedRelease

  try {
    const response = await fetch(APPCAST_URL, { signal: AbortSignal.timeout(4000) })
    const release = response.ok ? stableRelease(await response.text()) : null
    if (release) {
      cachedRelease = release
      refreshAfter = Date.now() + 5 * 60_000
      return release
    }
  } catch {
    // Keep serving the last known release while the feed is unavailable.
  }
  refreshAfter = Date.now() + 30_000
  return cachedRelease
}

export const getReleaseMeta = createServerFn({ method: 'GET' }).handler(
  async (): Promise<ReleaseMeta> => ({ ...FALLBACK_META, ...await latestPublishedRelease() }),
)
