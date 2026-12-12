import { useState } from 'react'
import { DownloadButton } from '~/components/Chrome'
import { GitHubIcon, GraphAppIcon, GraphMark, MonoIcon } from '~/components/Icons'
import { withBase } from '~/lib/base'
import { screenshot } from '~/lib/screenshots'
import { OPEN_SOURCE } from '~/lib/sponsors'
import type { ReleaseMeta } from '~/lib/release'

/* ============================================================================
   SECTION 5 — Pair Row #1: Real Screenshot Surface Switcher + 3D Icon Stack
   ============================================================================ */
type SurfaceTab = 'graph' | 'diff' | 'merge' | 'settings'

const SURFACE_SHOTS: Record<
  SurfaceTab,
  { src: string; alt: string; compact?: boolean }
> = {
  graph: {
    src: screenshot('history', { theme: 'light' }),
    alt: 'Graph Commit Graph in Light theme',
  },
  diff: {
    src: screenshot('diff-window'),
    alt: 'Graph Side-by-Side Diff Window with Tree-sitter syntax and File History',
  },
  merge: {
    src: screenshot('merge'),
    alt: 'Graph Three-Way Merge Conflict Resolver',
  },
  settings: {
    src: screenshot('settings-diff'),
    alt: 'Graph native macOS Diff Settings pane',
    compact: true,
  },
}

export function PlatformCraftPair() {
  const [surface, setSurface] = useState<SurfaceTab>('graph')
  const active = SURFACE_SHOTS[surface]

  return (
    <section
      className="pair-row"
      aria-label="Native macOS craft and CoreGraphics engine"
    >
      {/* Left Card: Real Surface Switcher */}
      <div className="bento-card pair-card">
        <div className="p-6 sm:p-9 pb-2 flex items-center justify-center min-h-[380px]">
          <div
            className={`w-full ${active.compact ? 'max-w-[480px]' : 'max-w-[580px]'}`}
          >
            <img
              key={active.src}
              src={active.src}
              alt={active.alt}
              className={
                surface === 'graph' ? 'real-shot-light' : 'real-shot'
              }
            />
          </div>
        </div>

        <div className="bento-inset pt-6 flex flex-col justify-end gap-7">
          <div className="run-in">
            <h2>Built for macOS 14 and macOS 26 Liquid Glass.</h2>{' '}
            <p>
              Transparent panes, wallpaper-tinted surfaces, and floating glass
              capsules—zero Electron, zero webviews, pure native Mac feel.
            </p>
          </div>

          <div className="space-y-2.5">
            <div className="flex flex-wrap items-center gap-2 text-[13px]">
              <span className="w-[68px] text-[var(--ink-faint)]">Views</span>
              {(
                [
                  { id: 'graph', label: 'Commit Graph' },
                  { id: 'diff', label: 'Diff Viewer' },
                  { id: 'merge', label: '3-Way Merge' },
                  { id: 'settings', label: 'Settings' },
                ] as const
              ).map((tab) => (
                <button
                  key={tab.id}
                  type="button"
                  onClick={() => setSurface(tab.id)}
                  className={`h-8 px-3.5 rounded-full text-[13px] transition-colors cursor-pointer ${
                    surface === tab.id
                      ? 'bg-[var(--ink)] text-[var(--paper)] font-medium'
                      : 'bg-[color-mix(in_srgb,var(--ink)_6%,transparent)] text-[var(--ink-body)] hover:bg-[color-mix(in_srgb,var(--ink)_11%,transparent)] hover:text-[var(--ink)]'
                  }`}
                >
                  {tab.label}
                </button>
              ))}
            </div>

            <div className="flex flex-wrap items-center gap-2 text-[13px]">
              <span className="w-[68px] text-[var(--ink-faint)]">Engine</span>
              {['SwiftUI', 'AppKit', 'CoreGraphics', 'Tree-sitter'].map(
                (tech) => (
                  <span key={tech} className="btn-pill-outline">
                    {tech}
                  </span>
                ),
              )}
            </div>
          </div>
        </div>
      </div>

      {/* Right Card: 3D Layered Official Graph Icon Stack */}
      <div className="bento-card pair-card">
        <div className="p-8 pb-2 flex items-center justify-center min-h-[380px]">
          <div
            className="icon-stack"
            title="Hover to inspect layers: SwiftUI · AppKit · CoreGraphics"
          >
            <div className="icon-stack-layer layer-3" />
            <div className="icon-stack-layer layer-2" />
            <div className="icon-stack-layer layer-1">
              <GraphMark className="w-[82px] h-[82px] brand-mark -rotate-45 drop-shadow-[0_6px_14px_rgba(0,34,255,0.28)]" />
            </div>
          </div>
        </div>

        <div className="bento-inset pt-6 flex flex-col justify-end">
          <div className="run-in">
            <h2>Engineered for speed down to CoreGraphics.</h2>{' '}
            <p>
              Long lists—commit history, changed files, wrapped diffs, and paged
              reflogs—bypass SwiftUI row overhead with recycled AppKit cells and
              O(1) height calculations, staying smooth at 120 Hz.
            </p>
          </div>
        </div>
      </div>
    </section>
  )
}

/* ============================================================================
   SECTION 6 — Pair Row #2: Real Working Copy Staging & A/B File History
   ============================================================================ */
export function StagingHistoryPair() {
  return (
    <section
      className="pair-row"
      aria-label="Working copy staging and A/B file history"
    >
      {/* Left: Real Changes + Inline Hunk Staging + AI Commit Composer */}
      <div className="bento-card pair-card">
        <div className="p-6 sm:p-9 pb-2 flex items-center justify-center min-h-[390px]">
          <div className="w-full max-w-[590px]">
            <img
              src={screenshot('changes')}
              alt="Graph Working Copy staging view showing staged/unstaged files, inline hunk actions, and commit composer with AI sparkle"
              className="real-shot"
            />
          </div>
        </div>

        <div className="bento-inset pt-6 flex flex-col justify-end">
          <div className="run-in">
            <h2>Stage by file, hunk, or line.</h2>{' '}
            <p>
              Inspect changes side by side with curved ribbons, revert or delete
              unstaged files with <code>⌘⌫</code>, build scoped stashes, amend
              in place, or reshape branches with visual interactive rebase.
            </p>
          </div>
        </div>
      </div>

      {/* Right: Real Standalone Side-by-Side Diff Window + File History */}
      <div className="bento-card pair-card">
        <div className="p-6 sm:p-9 pb-2 flex items-center justify-center min-h-[390px]">
          <div className="w-full max-w-[590px]">
            <img
              src={screenshot('diff-window')}
              alt="Graph standalone Diff Window showing Side by Side Swift diff and History of Surface.swift A/B selector"
              className="real-shot"
            />
          </div>
        </div>

        <div className="bento-inset pt-6 flex flex-col justify-end">
          <div className="run-in">
            <h2>Compare any two points in time.</h2>{' '}
            <p>
              Open multi-file two-dot or merge-base Compare windows, pick A/B
              file revisions, inspect blame gutters with prior-commit jumps,
              find inside diffs, and view visual image or submodule gitlink
              changes.
            </p>
          </div>
        </div>
      </div>
    </section>
  )
}

/* ============================================================================
   SECTION 7 — Deep Local Tool Integration (Graph Dark Slate #1e2330 + CSS 3D)
   ============================================================================ */
interface ToolWallSlot {
  id: string
  name?: string
  src?: string
  /** Optional subtle brand glow under the icon socket on hover */
  glow?: string
  /** Subtle baseline Z-offset in px for gentle sculptural relief */
  lift?: number
}

/**
 * 4×4 architectural tray pitched along the upper-right diagonal in pure CSS 3D.
 * Real macOS 26 Dark Liquid Glass app icons populate the diagonal plane while
 * lower-left slots stay quiet recessed sockets to keep editorial copy clear.
 */
const TOOL_WALL_SLOTS: ToolWallSlot[] = [
  // Row 1 (uppermost sweep)
  { id: 'slot-0', name: 'Cursor', src: withBase('/tools/cursor.png'), glow: 'rgba(210, 220, 240, 0.24)', lift: 18 },
  { id: 'slot-1', name: 'Claude Code', src: withBase('/tools/claude.png'), glow: 'rgba(232, 118, 72, 0.34)', lift: 24 },
  { id: 'slot-2', name: 'Ghostty', src: withBase('/tools/ghostty.png'), glow: 'rgba(72, 128, 255, 0.34)', lift: 20 },
  { id: 'slot-3', name: 'VS Code', src: withBase('/tools/vscode.png'), glow: 'rgba(42, 162, 248, 0.32)', lift: 16 },
  // Row 2
  { id: 'slot-4', name: 'Zed', src: withBase('/tools/zed.png'), glow: 'rgba(220, 228, 244, 0.24)', lift: 22 },
  { id: 'slot-5', name: 'OpenCode', src: withBase('/tools/opencode.png'), glow: 'rgba(224, 220, 210, 0.24)', lift: 28 },
  { id: 'slot-6', name: 'Xcode', src: withBase('/tools/xcode.png'), glow: 'rgba(48, 152, 255, 0.34)', lift: 22 },
  { id: 'slot-7', name: 'iTerm2', src: withBase('/tools/iterm.png'), glow: 'rgba(54, 214, 110, 0.3)', lift: 16 },
  // Row 3 (diagonal edge hugging the right side)
  { id: 'slot-8' },
  { id: 'slot-9', name: 'Codex', src: withBase('/tools/chatgpt.png'), glow: 'rgba(228, 232, 240, 0.26)', lift: 22 },
  { id: 'slot-10', name: 'Antigravity', src: withBase('/tools/antigravity.png'), glow: 'rgba(92, 164, 255, 0.32)', lift: 26 },
  { id: 'slot-11', name: 'Terminal', src: withBase('/tools/terminal.png'), glow: 'rgba(210, 216, 224, 0.22)', lift: 18 },
  // Row 4 (quiet architectural fade-out sockets along the lower diagonal)
  { id: 'slot-12' },
  { id: 'slot-13' },
  { id: 'slot-14', name: 'Graph', src: withBase('/icon-dark.png'), glow: 'rgba(56, 112, 255, 0.34)', lift: 20 },
  { id: 'slot-15' },
]

export function IntegrationsCard() {
  return (
    <section
      className="bento-card bento-card-deep dark-surface relative min-h-[760px] lg:min-h-[820px] flex flex-col justify-end overflow-hidden"
      aria-label="Deep local tool integration"
    >
      {/* Upper-right CSS 3D Perspective Icon Stage (Zero WebGL) */}
      <div
        className="tool-wall-stage relative lg:absolute inset-x-0 top-0 h-[360px] sm:h-[420px] lg:h-full overflow-hidden select-none"
        aria-label="Supported macOS editors, terminals, and local AI tools"
      >
        {/* Subtle ambient architectural rim light in Graph's cobalt & merge-purple tones */}
        <div
          className="absolute inset-0 pointer-events-none"
          aria-hidden="true"
          style={{
            background:
              'radial-gradient(50% 56% at 74% 30%, rgba(52, 126, 245, 0.14) 0%, rgba(140, 92, 242, 0.06) 44%, transparent 76%)',
          }}
        />

        {/* Tilted 3D CSS plane aligned along the upper-right diagonal */}
        <div className="tool-wall-plane">
          {TOOL_WALL_SLOTS.map((slot) =>
            slot.src && slot.name ? (
              <div
                key={slot.id}
                className="tool-socket tool-socket-filled"
                style={
                  {
                    '--icon-glow': slot.glow ?? 'rgba(255, 255, 255, 0.2)',
                    '--icon-lift': `${slot.lift ?? 20}px`,
                  } as React.CSSProperties
                }
              >
                <span className="tool-socket-shadow" aria-hidden="true" />
                <div className="tool-keycap">
                  <img
                    src={slot.src}
                    alt={slot.name}
                    width={106}
                    height={106}
                    decoding="async"
                    draggable={false}
                    className="w-full h-full object-contain block"
                  />
                </div>
                <span className="tool-label">{slot.name}</span>
              </div>
            ) : (
              <div
                key={slot.id}
                className="tool-socket tool-socket-empty"
                aria-hidden="true"
              />
            ),
          )}
        </div>

        {/* Seamless editorial fade protecting bottom-left copy & soft outer depth */}
        <div
          className="absolute inset-0 pointer-events-none"
          aria-hidden="true"
          style={{
            background:
              'radial-gradient(54% 62% at 20% 82%, rgba(30,35,48,0.98) 0%, rgba(30,35,48,0.82) 52%, transparent 100%), linear-gradient(180deg, rgba(30,35,48,0.52) 0%, transparent 18%, transparent 82%, rgba(30,35,48,0.72) 100%)',
          }}
        />
      </div>

      {/* Bottom-left Pure Editorial Copy */}
      <div className="bento-inset relative z-10 max-w-[600px] space-y-12 pointer-events-none">
        <div className="run-in pointer-events-auto">
          <h2>Deep local tool integration.</h2>{' '}
          <p>
            Graph discovers your installed editors, terminals, and local AI CLIs
            automatically. No cloud proxy, no extra subscriptions, and zero
            source code leaving your machine.
          </p>
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-2 gap-8 pointer-events-auto">
          <div className="space-y-3">
            <MonoIcon
              name="launch"
              className="w-10 h-10 text-[var(--ink-body)]"
            />
            <h3 className="m-0 text-[14px] font-medium text-[var(--ink)]">
              Quick Launch (30+ Apps)
            </h3>
            <p className="m-0 text-[14px] leading-[1.45] text-[var(--ink-muted)]">
              Auto-detects Cursor, Zed, VS Code, Xcode, Windsurf, JetBrains
              IDEs, Ghostty, Warp, iTerm, and custom apps—remembering your
              favorite editor and terminal.
            </p>
          </div>

          <div className="space-y-3">
            <MonoIcon
              name="sparkles"
              className="w-10 h-10 text-[var(--ink-body)]"
            />
            <h3 className="m-0 text-[14px] font-medium text-[var(--ink)]">
              Local AI, Quick Commit &amp; CLI
            </h3>
            <p className="m-0 text-[14px] leading-[1.45] text-[var(--ink-muted)]">
              Pipes staged diffs to OpenCode, Claude Code, Codex, Gemini CLI, or
              custom commands—and summons floating Quick Commit from a global
              shortcut, menu bar companion, or <code>graph quick</code>.
            </p>
          </div>
        </div>
      </div>
    </section>
  )
}

/* ============================================================================
   SECTION 8 — 4×3 Capabilities Grid (Centered, 1px Monoline Icons)
   ============================================================================ */
const CAPABILITIES = [
  {
    icon: 'native' as const,
    title: 'Native macOS',
    desc: 'SwiftUI and AppKit with Liquid Glass on macOS 26.',
  },
  {
    icon: 'speed' as const,
    title: '120 Hz smooth',
    desc: 'Virtualized tables stay inside an 8.3 ms frame budget.',
  },
  {
    icon: 'keyboard' as const,
    title: 'Keyboard first',
    desc: 'Switch panes, jump hunks, and filter refs without a mouse.',
  },
  {
    icon: 'syntax' as const,
    title: 'Tree-sitter syntax',
    desc: 'Accurate highlighting for Swift, TypeScript, JS, and Python.',
  },
  {
    icon: 'git' as const,
    title: 'Zero sandbox',
    desc: 'Runs your system git directly with hooks and ssh config.',
  },
  {
    icon: 'lock' as const,
    title: 'Private repos',
    desc: 'Bundled Askpass helper for SSH keys and HTTPS tokens.',
  },
  {
    icon: 'worktree' as const,
    title: 'Git worktrees',
    desc: 'Create, inspect, and switch parallel branches natively.',
  },
  {
    icon: 'updates' as const,
    title: 'Sparkle updates',
    desc: 'Signed DMG builds with quiet, automatic in-app updates.',
  },
  {
    icon: 'terminal' as const,
    title: 'Quick Commit & CLI',
    desc: 'Floating panel, menu bar companion, and bundled graph CLI.',
  },
  {
    icon: 'search' as const,
    title: 'Full-history search',
    desc: 'Filter by message, author, SHA, path, dates, and pickaxe -S/-G.',
  },
  {
    icon: 'history' as const,
    title: 'Blame & Reflog',
    desc: 'Inline blame gutters, paged reflog recovery, and one-click undo.',
  },
  {
    icon: 'layers' as const,
    title: 'Submodules & Sync',
    desc: 'Nested submodule sidebar, gitlink diff cards, and auto-fetch.',
  },
]

export function CapabilitiesGrid() {
  return (
    <section
      className="bento-card py-[clamp(64px,8vw,116px)] px-[clamp(24px,4.5vw,65px)]"
      aria-label="Core capabilities"
    >
      <div className="mx-auto max-w-[76rem] grid grid-cols-2 lg:grid-cols-4 gap-x-[clamp(1.5rem,3vw,3rem)] gap-y-[clamp(3rem,6.5vw,5.5rem)]">
        {CAPABILITIES.map((cap) => (
          <div
            key={cap.title}
            className="flex flex-col items-center text-center gap-3.5"
          >
            <MonoIcon
              name={cap.icon}
              className="w-[56px] h-[56px] sm:w-[64px] sm:h-[64px] text-[var(--ink-body)]"
            />
            <div className="space-y-1.5 max-w-[230px]">
              <h3 className="m-0 text-[clamp(16px,1.4vw,20px)] font-normal tracking-[-0.015em] text-[var(--ink)]">
                {cap.title}
              </h3>
              <p className="m-0 text-[clamp(14px,1.25vw,18px)] leading-[1.32] tracking-[-0.01em] text-[var(--ink-muted)]">
                {cap.desc}
              </p>
            </div>
          </div>
        ))}
      </div>
    </section>
  )
}

/* ============================================================================
   SECTION 9 — Unboxed Bottom CTA directly on Canvas
   ============================================================================ */
export function BottomCta({ meta }: { meta: ReleaseMeta }) {
  return (
    <section
      className="px-[clamp(18px,4.4vw,65px)] py-[clamp(64px,7vw,108px)] flex flex-col md:flex-row items-start md:items-center justify-between gap-8"
      aria-label="Download Graph"
    >
      <div className="flex items-center gap-5 sm:gap-6">
        <GraphAppIcon size={72} />
        <h2 className="m-0 text-[clamp(24px,2.4vw,34px)] font-normal leading-[1.1] tracking-[-0.035em] text-[var(--ink)]">
          Download your favorite new Git client
        </h2>
      </div>

      <div className="flex flex-wrap items-center gap-2.5 shrink-0">
        <DownloadButton meta={meta} label="Download" />
        <a
          href={OPEN_SOURCE.repoUrl}
          target="_blank"
          rel="noreferrer"
          className="btn-pill btn-pill-secondary"
        >
          <GitHubIcon className="w-[17px] h-[17px]" />
          <span>GitHub</span>
        </a>
      </div>
    </section>
  )
}
