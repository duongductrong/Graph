import { Link } from '@tanstack/react-router'
import { DownloadButton, useThemeToggle } from '~/components/Chrome'
import { HomeSection } from '~/components/ShowcaseTop'
import { GitHubIcon, GraphAppIcon, MonoIcon } from '~/components/Icons'
import { withBase } from '~/lib/base'
import { screenshot } from '~/lib/screenshots'
import { OPEN_SOURCE } from '~/lib/sponsors'
import type { ReleaseMeta } from '~/lib/release'

/* ============================================================================
   Two screenshot cards: staging & compare
   ============================================================================ */
export function StagingComparePair() {
  const { theme } = useThemeToggle()

  return (
    <section aria-label="Working copy staging and A/B file history" className="grid grid-cols-1 lg:grid-cols-2 gap-4">
      <article className="card flex flex-col">
        <div className="sky-stage !rounded-none flex items-center justify-center p-5 sm:p-9 min-h-[300px] sm:min-h-[400px]">
          <img
            src={screenshot('changes')}
            alt="Graph Working Copy staging view showing staged and unstaged files, inline hunk actions, and the commit composer"
            className="real-shot relative z-10 max-w-[600px]"
            loading="lazy"
          />
        </div>
        <div className="run-in p-6 sm:p-9">
          <h3>Stage by file, hunk, or line.</h3>{' '}
          <p>
            Revert or delete unstaged files with <code>⌘⌫</code>, build scoped stashes, amend in
            place, or reshape branches with visual interactive rebase.
          </p>
        </div>
      </article>

      <article className="card flex flex-col">
        <div className="sky-stage !rounded-none flex items-center justify-center p-5 sm:p-9 min-h-[300px] sm:min-h-[400px]">
          <img
            src={screenshot('diff-window', { theme: theme === 'light' ? 'light' : 'dark' })}
            alt="Graph standalone Diff Window showing a side-by-side Swift diff and the file history A/B selector"
            className="real-shot relative z-10 max-w-[600px]"
            loading="lazy"
          />
        </div>
        <div className="run-in p-6 sm:p-9">
          <h3>Compare any two points in time.</h3>{' '}
          <p>
            Open two-dot or merge-base Compare windows, pick A/B file revisions, jump through
            blame, find inside diffs, and view image or submodule changes.
          </p>
        </div>
      </article>
    </section>
  )
}

/* ============================================================================
   Native craft — two text cards with engine chips
   ============================================================================ */
export function CraftPair() {
  return (
    <section aria-label="Native macOS craft and CoreGraphics engine" className="grid grid-cols-1 md:grid-cols-2 gap-4">
      <article className="card p-6 sm:p-9 flex flex-col gap-8">
        <MonoIcon name="native" className="w-9 h-9 text-[var(--ink)]" />
        <div className="run-in">
          <h3>Built for macOS 14 and macOS 26 Liquid Glass.</h3>{' '}
          <p>
            Transparent panes, wallpaper-tinted surfaces, and floating glass capsules—pure native
            Mac feel from the first click.
          </p>
        </div>
        <div className="mt-auto flex flex-wrap gap-2">
          {['SwiftUI', 'AppKit', 'CoreGraphics', 'Tree-sitter'].map((tech) => (
            <span key={tech} className="chip chip-outline">
              {tech}
            </span>
          ))}
        </div>
      </article>

      <article className="card p-6 sm:p-9 flex flex-col gap-8">
        <MonoIcon name="speed" className="w-9 h-9 text-[var(--ink)]" />
        <div className="run-in">
          <h3>Engineered for speed down to CoreGraphics.</h3>{' '}
          <p>
            Commit history, changed files, wrapped diffs, and paged reflogs bypass SwiftUI row
            overhead with recycled AppKit cells and O(1) height math.
          </p>
        </div>
        <div className="mt-auto flex flex-wrap gap-2">
          {['120 Hz', '8.3 ms frame budget', 'O(1) row heights'].map((tech) => (
            <span key={tech} className="chip chip-outline">
              {tech}
            </span>
          ))}
        </div>
      </article>
    </section>
  )
}

/* ============================================================================
   Local tool integrations
   ============================================================================ */
const TOOLS = [
  { name: 'Claude Code', src: '/tools/claude.png' },
  { name: 'Codex', src: '/tools/chatgpt.png' },
  { name: 'OpenCode', src: '/tools/opencode.png' },
  { name: 'Cursor', src: '/tools/cursor.png' },
  { name: 'VS Code', src: '/tools/vscode.png' },
  { name: 'Zed', src: '/tools/zed.png' },
  { name: 'Xcode', src: '/tools/xcode.png' },
  { name: 'Antigravity', src: '/tools/antigravity.png' },
  { name: 'Ghostty', src: '/tools/ghostty.png' },
  { name: 'iTerm2', src: '/tools/iterm.png' },
  { name: 'Terminal', src: '/tools/terminal.png' },
]

export function IntegrationsSection() {
  return (
    <HomeSection
      id="integrations"
      label="Deep local tool integration"
      title="Works with the tools you already use."
      description="Graph discovers your editors, terminals, and local AI CLIs automatically. No cloud proxy, no extra subscriptions, and no source code leaving your Mac."
    >
      <div className="grid grid-cols-3 sm:grid-cols-4 lg:grid-cols-6 gap-3">
        {TOOLS.map((tool) => (
          <div key={tool.name} className="tool-tile">
            <img src={withBase(tool.src)} alt="" width={64} height={64} loading="lazy" decoding="async" />
            <span>{tool.name}</span>
          </div>
        ))}
        <div className="tool-tile justify-center">
          <span className="text-[22px] font-semibold tracking-[-0.03em] text-[var(--ink)]">30+</span>
          <span>apps supported</span>
        </div>
      </div>

      <div className="grid grid-cols-1 md:grid-cols-2 gap-x-10 gap-y-8 max-w-5xl">
        <div className="feature-item">
          <MonoIcon name="launch" className="feature-icon" />
          <p>
            <strong>Quick Launch.</strong> Auto-detects Cursor, Zed, VS Code, Xcode, Windsurf,
            JetBrains IDEs, Ghostty, Warp, iTerm, and custom apps—remembering your favorite editor
            and terminal.
          </p>
        </div>
        <div className="feature-item">
          <MonoIcon name="sparkles" className="feature-icon" />
          <p>
            <strong>Local AI, Quick Commit &amp; CLI.</strong> Pipe staged diffs to OpenCode, Claude
            Code, Codex, Gemini CLI, or custom commands—and summon Quick Commit from a global
            shortcut, the menu bar, or <code>graph quick</code>.
          </p>
        </div>
      </div>
    </HomeSection>
  )
}

/* ============================================================================
   Bottom CTA
   ============================================================================ */
export function BottomCta({ meta }: { meta: ReleaseMeta }) {
  return (
    <section aria-label="Download Graph" className="card soft-stage px-6 py-12 sm:px-12 sm:py-16 flex flex-col items-center text-center gap-6">
      <GraphAppIcon size={72} />
      <h2 className="lead-heading max-w-2xl">
        <span>Download your favorite new Git client. </span>
        <span className="muted">Free, open source, and native on your Mac.</span>
      </h2>
      <div className="flex flex-wrap items-center justify-center gap-3">
        <DownloadButton meta={meta} size="lg" />
        <a href={OPEN_SOURCE.repoUrl} target="_blank" rel="noreferrer" className="btn btn-outline btn-lg">
          <GitHubIcon className="w-4 h-4" />
          <span>Star on GitHub</span>
        </a>
      </div>
      <p className="m-0 text-[13px] text-[var(--ink-muted)]">
        v{meta.version} · {meta.minMacOS} ·{' '}
        <Link to="/changelog" className="text-link">
          Release notes
        </Link>
      </p>
    </section>
  )
}
