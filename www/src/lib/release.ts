import { createServerFn } from '@tanstack/react-start'
import fs from 'node:fs/promises'
import path from 'node:path'

export interface ReleaseMeta {
  version: string
  build: string
  minMacOS: string
  repoUrl: string
  releasesUrl: string
  downloadUrl: string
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
  repoUrl: 'https://github.com/duongductrong/Graph',
  releasesUrl: 'https://github.com/duongductrong/Graph/releases',
  downloadUrl: 'https://github.com/duongductrong/Graph/releases/latest',
  copyright: '© 2026 Trong Duong',
  changelogEntries: [
    {
      version: '1.0.0',
      date: '2026-12',
      title: 'Initial release',
      items: [
        'Virtualized 120 Hz commit graph rendered with AppKit and CoreGraphics inside an 8.3 ms frame budget.',
        'Side-by-side, unified, and inline diff viewer with word-level LCS highlights, connector ribbons, and Tree-sitter syntax highlighting.',
        'Inline hunk staging, unstaging, and discard actions with zero layout shift on hover.',
        'Visual three-way merge conflict resolver (Ours / Result / Theirs) with base comparison and one-click resolution.',
        'Local AI commit message generation piping staged diffs to Claude Code, Codex, Gemini CLI, OpenCode, or custom commands.',
        'Private repository authentication via bundled graph-askpass, SSH agent discovery, GitHub CLI, and HTTPS tokens.',
        'Multi-repository draggable Liquid Glass tab strip, Git worktrees, Quick Launch for 30+ editors and terminals, and Sparkle in-app updates.',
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
