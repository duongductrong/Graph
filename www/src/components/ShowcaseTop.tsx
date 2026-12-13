import { useState, type ReactNode } from 'react'
import { Link } from '@tanstack/react-router'
import { useThemeToggle } from '~/components/Chrome'
import { MonoIcon } from '~/components/Icons'
import { screenshot, type ScreenshotName } from '~/lib/screenshots'

type IconName = Parameters<typeof MonoIcon>[0]['name']

/* ============================================================================
   Shared section wrapper — semibold lead sentence + muted run-on copy
   ============================================================================ */
export function HomeSection({
  id,
  title,
  description,
  children,
  label,
}: {
  id?: string
  title: ReactNode
  description?: ReactNode
  children: ReactNode
  label?: string
}) {
  return (
    <section id={id} aria-label={label} className="scroll-mt-28 flex flex-col gap-10">
      <h2 className="lead-heading">
        <span>{title} </span>
        {description && <span className="muted">{description}</span>}
      </h2>
      {children}
    </section>
  )
}

/* ============================================================================
   Features grid
   ============================================================================ */
const FEATURES: Array<{ icon: IconName; title: string; desc: ReactNode }> = [
  { icon: 'native', title: 'Native macOS.', desc: 'SwiftUI and AppKit, with Liquid Glass on macOS 26. No Electron, no webviews.' },
  { icon: 'speed', title: '120 Hz smooth.', desc: 'Virtualized tables with recycled CoreGraphics cells stay inside an 8.3 ms frame budget.' },
  { icon: 'search', title: 'Full-history search.', desc: 'Filter by message, author, SHA, path, dates, and pickaxe -S/-G.' },
  { icon: 'syntax', title: 'Diffs with blame.', desc: 'Side by Side, Blocks, or Unified, with Tree-sitter syntax and word-level highlights.' },
  { icon: 'git', title: '3-way merge.', desc: 'Resolve conflicts across Ours, Result, and Theirs with Base in view.' },
  { icon: 'layers', title: 'Interactive rebase.', desc: 'Reorder, squash, reword, and drop commits visually, without a todo file.' },
  { icon: 'history', title: 'Reflog recovery.', desc: 'Paged reflog, dangling commit detection, branch restore, and one-click undo.' },
  { icon: 'worktree', title: 'Git worktrees.', desc: 'Create, inspect, and switch parallel checkouts natively.' },
  { icon: 'sparkles', title: 'Local AI commits.', desc: 'Messages and split suggestions from Claude Code, Codex, Gemini CLI, or OpenCode.' },
  { icon: 'terminal', title: 'Quick Commit & CLI.', desc: 'Floating panel, menu bar companion, global shortcut, and the bundled graph CLI.' },
  { icon: 'keyboard', title: 'Keyboard first.', desc: 'Switch panes, jump between hunks, and filter refs without reaching for the mouse.' },
  { icon: 'lock', title: 'Private repos.', desc: 'Bundled Askpass helper answers SSH passphrases and HTTPS tokens inline.' },
  { icon: 'git', title: 'Zero sandbox.', desc: 'Runs your system git directly, with your hooks, signing keys, and SSH config.' },
  { icon: 'layers', title: 'Submodules.', desc: 'Nested submodule sidebar, recursive clone, and gitlink diff cards.' },
  { icon: 'history', title: 'Compare anything.', desc: 'Diff any two branches, tags, or commits in one multi-file window.' },
  { icon: 'launch', title: 'Quick Launch.', desc: 'Open the repo in 30+ editors and terminals, remembering your favorites.' },
  { icon: 'updates', title: 'Sparkle updates.', desc: 'Signed builds with quiet, automatic in-app updates.' },
]

const INITIAL_FEATURES = 12

export function FeaturesGrid() {
  const [expanded, setExpanded] = useState(false)
  const visible = expanded ? FEATURES : FEATURES.slice(0, INITIAL_FEATURES)

  return (
    <HomeSection
      id="features"
      label="Features"
      title="Thoughtfully crafted, down to the commit."
      description="Every Git workflow you reach for daily, engineered for speed and clarity on macOS."
    >
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-x-10 gap-y-10">
        {visible.map((feature) => (
          <div key={feature.title} className="feature-item">
            <MonoIcon name={feature.icon} className="feature-icon" />
            <p>
              <strong>{feature.title}</strong> {feature.desc}
            </p>
          </div>
        ))}
      </div>

      {FEATURES.length > INITIAL_FEATURES && (
        <div className="flex justify-center">
          <button
            type="button"
            onClick={() => setExpanded((v) => !v)}
            aria-expanded={expanded}
            className="btn btn-secondary btn-sm"
          >
            {expanded ? 'Show fewer' : `View all ${FEATURES.length} features`}
            <svg
              viewBox="0 0 16 16"
              fill="none"
              className={`w-3.5 h-3.5 transition-transform ${expanded ? 'rotate-180' : ''}`}
              aria-hidden="true"
            >
              <path d="m4 6 4 4 4-4" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" strokeLinejoin="round" />
            </svg>
          </button>
        </div>
      )}
    </HomeSection>
  )
}

/* ============================================================================
   Workflow — accordion beside a live screenshot stage
   ============================================================================ */
interface WorkflowStep {
  id: string
  title: string
  description: string
  codeHint: string
  shot: ScreenshotName
  themed?: boolean
  compact?: boolean
  alt: string
}

const WORKFLOW_STEPS: WorkflowStep[] = [
  {
    id: 'graph',
    title: 'Trace and search complex histories at 120 Hz.',
    description:
      'Commit rows render inside an AppKit NSTableView with CoreGraphics cells and O(1) row-height math. Search full history by message, author, SHA, path, dates, or pickaxe (-S/-G), and ⌘-click any two commits to compare.',
    codeHint: 'CommitGraphTableView · Full-History Search',
    shot: 'history',
    themed: true,
    alt: 'Graph multi-lane colored commit graph',
  },
  {
    id: 'diff',
    title: 'Review diffs with blame, binary view, and word-level LCS.',
    description:
      'Switch between Side by Side, Blocks, and Unified modes with Tree-sitter syntax, inline blame gutters and prior-commit navigation, find-in-diff, visual image diffs, and dedicated gitlink cards for submodules.',
    codeHint: 'DiffParser + Blame + Tree-sitter',
    shot: 'diff-window',
    themed: true,
    alt: 'Graph standalone side-by-side diff window with file history',
  },
  {
    id: 'hunk',
    title: 'Stage by file, hunk, or line—and rebase visually.',
    description:
      'Hover any hunk or line for glass actions that never shift layout height, discard or delete unstaged files with ⌘⌫, craft scoped stashes, and reorder history with an interactive rebase sheet.',
    codeHint: 'HunkPatch + InteractiveRebasePlan',
    shot: 'changes',
    alt: 'Graph working copy changes with inline hunk actions',
  },
  {
    id: 'merge',
    title: 'Resolve three-way merges and recover safely from reflog.',
    description:
      'Inspect Current HEAD (blue A) and Incoming (purple B) beside the live merged result and Base. Recover lost commits with a virtualized 500-row paged Reflog, dangling detection, and one-click undo.',
    codeHint: 'ConflictParser + Reflog Recovery',
    shot: 'merge',
    alt: 'Graph three-way merge conflict resolver',
  },
  {
    id: 'ai',
    title: 'Draft commits with local AI, Quick Commit, and graph CLI.',
    description:
      'Pipe staged diffs to OpenCode, Claude Code, Codex, Gemini CLI, or custom commands. Summon the floating Quick Commit panel via global shortcut, menu bar companion, or the bundled graph CLI with split commit groups.',
    codeHint: 'AIProvider + QuickCommit + graph CLI',
    shot: 'settings-ai',
    compact: true,
    alt: 'Graph AI commit message writer settings',
  },
]

export function WorkflowSection() {
  const { theme } = useThemeToggle()
  const [activeIdx, setActiveIdx] = useState(0)
  const step = WORKFLOW_STEPS[activeIdx]
  const src = screenshot(step.shot, {
    theme: step.themed && theme === 'light' ? 'light' : 'dark',
  })

  return (
    <HomeSection
      id="workflow"
      label="Git workflow"
      title="A Git workflow built for speed."
      description="From the first log to the final push, every step stays fast, visual, and on your Mac."
    >
      <div className="grid grid-cols-1 lg:grid-cols-[minmax(0,0.8fr)_minmax(0,1.2fr)] gap-8 lg:gap-14 items-start">
        <div>
          {WORKFLOW_STEPS.map((item, idx) => {
            const open = idx === activeIdx
            return (
              <div key={item.id} className={`workflow-item ${open ? 'is-open' : ''}`}>
                <button
                  type="button"
                  onClick={() => setActiveIdx(idx)}
                  aria-expanded={open}
                  className="workflow-trigger"
                >
                  <span>{item.title}</span>
                  <span className="plus-mark" aria-hidden="true">
                    +
                  </span>
                </button>
                {open && (
                  <div className="pb-6 pr-10 space-y-3">
                    <p className="m-0 text-[14.5px] leading-[1.6] text-[var(--ink-muted)]">
                      {item.description}
                    </p>
                    <code className="chip font-mono text-[11.5px]">{item.codeHint}</code>
                  </div>
                )}
              </div>
            )
          })}

          <div className="pt-6 flex flex-wrap items-center gap-3">
            <Link to="/changelog" className="btn btn-outline btn-sm">
              Read the changelog
            </Link>
            <span className="text-[13px] text-[var(--ink-faint)]">
              Pure Foundation logic powers every screen.
            </span>
          </div>
        </div>

        <div className="sky-stage lg:sticky lg:top-28 p-5 sm:p-10 flex items-center justify-center min-h-[320px] sm:min-h-[460px]">
          <div className={`relative z-10 w-full ${step.compact ? 'max-w-[520px]' : 'max-w-[720px]'}`}>
            <img key={src} src={src} alt={step.alt} className="real-shot shot-in" />
          </div>
        </div>
      </div>
    </HomeSection>
  )
}

/* ============================================================================
   Repository switcher story
   ============================================================================ */
export function SwitcherStory() {
  return (
    <section
      aria-label="System Git, Askpass, and Worktrees"
      className="grid grid-cols-1 lg:grid-cols-2 gap-4"
    >
      <div className="soft-stage flex items-center justify-center p-5 sm:p-10 min-h-[320px]">
        <img
          src={screenshot('switcher')}
          alt="Graph light theme showing the Repository Switcher popover over the commit graph"
          className="real-shot-soft max-w-[640px]"
        />
      </div>

      <div className="card flex flex-col justify-center gap-10 p-6 sm:p-10 lg:p-12">
        <div className="run-in">
          <h2>
            Every repository and worktree, one <code>⇧⌘O</code> away.
          </h2>{' '}
          <p>
            No sandbox, no bundled Git clone, no duplicate config. Graph runs your system{' '}
            <code>git</code> directly—so your SSH agent, hooks, signing keys, and credential
            helpers work out of the box.
          </p>
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-2 gap-8">
          <div className="feature-item">
            <MonoIcon name="lock" className="feature-icon" />
            <p>
              <strong>System Git &amp; Askpass.</strong> A bundled <code>graph-askpass</code>{' '}
              helper answers SSH passphrases and HTTPS tokens inline, with GitHub CLI and SSH
              agent discovery built in.
            </p>
          </div>
          <div className="feature-item">
            <MonoIcon name="worktree" className="feature-icon" />
            <p>
              <strong>Worktrees, submodules &amp; tabs.</strong> Switch worktrees, browse nested
              submodules, drag Liquid Glass tabs, and see ahead/behind counts from silent
              auto-fetch.
            </p>
          </div>
        </div>
      </div>
    </section>
  )
}
