import { createServerFn } from '@tanstack/react-start'
import fs from 'node:fs/promises'
import path from 'node:path'
import { withBase } from '~/lib/base'

export interface ReleaseMeta {
  version: string
  build: string
  minMacOS: string
  downloadUrl: string
  comingSoon: boolean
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
  downloadUrl: withBase('/changelog'),
  comingSoon: true,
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

// ponytail: reads parent project.yml once per SSR request; cache or bundle JSON if deployed standalone without repo root.
export const getReleaseMeta = createServerFn({ method: 'GET' }).handler(
  async (): Promise<ReleaseMeta> => {
    try {
      const projectYmlPath = path.resolve(process.cwd(), '../project.yml')
      const raw = await fs.readFile(projectYmlPath, 'utf8')
      const version =
        raw.match(/MARKETING_VERSION:\s*"([^"]+)"/)?.[1] ??
        FALLBACK_META.version
      const build =
        raw.match(/CURRENT_PROJECT_VERSION:\s*"([^"]+)"/)?.[1] ??
        FALLBACK_META.build
      const macOS =
        raw.match(/macOS:\s*"([^"]+)"/)?.[1]?.replace(/\.0$/, '') ?? '14'
      const copyright =
        raw.match(/INFOPLIST_KEY_NSHumanReadableCopyright:\s*"([^"]+)"/)?.[1] ??
        FALLBACK_META.copyright

      return {
        ...FALLBACK_META,
        version,
        build,
        minMacOS: `macOS ${macOS}+`,
        copyright,
      }
    } catch {
      return FALLBACK_META
    }
  },
)
