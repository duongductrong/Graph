import { useState } from 'react'
import { Link } from '@tanstack/react-router'
import { MonoIcon } from '~/components/Icons'
import { withBase } from '~/lib/base'

/* ============================================================================
   SECTION 2 — Midnight Slate Editorial Intro Card (#12151e, matched to Graph.app)
   ============================================================================ */
export function IntroCard() {
  return (
    <section
      className="bento-card bento-card-pitch dark-surface relative flex flex-col justify-between min-h-[680px] lg:min-h-[var(--row-h)]"
      aria-label="Product overview"
    >
      <div className="bento-inset relative z-20 max-w-[660px] space-y-6">
        <div className="run-in">
          <h2>
            Graph is a native macOS Git client built for dense repositories,
            instant diffs, and zero friction.
          </h2>{' '}
          <p>
            Read multi-lane commit graphs at 120 Hz, search full history with
            pickaxe filters, inspect blame and gitlink diffs, resolve three-way
            merges visually, recover from reflog, and ship from Quick Commit
            with your own local AI CLI.
          </p>
        </div>

        <p className="m-0 text-[var(--text-prose)] leading-[1.32] tracking-[-0.015em] text-[var(--ink-muted)]">
          All wrapped in one continuous Liquid Glass sheet.
        </p>
      </div>

      {/* Angled 3D-perspective close-up of real Graph.app Commit Graph fading into #12151e */}
      <div
        className="relative w-full h-[400px] sm:h-[490px] overflow-hidden -mt-10 select-none"
        aria-hidden="true"
      >
        <div
          className="absolute left-[4%] sm:left-[9%] top-[8%] w-[1080px] rounded-[18px] overflow-hidden shadow-[0_40px_110px_rgba(4,7,14,0.88)] ring-1 ring-white/[0.12]"
          style={{
            transform:
              'perspective(1300px) rotateX(32deg) rotateZ(-12deg) scale(1.06)',
            transformOrigin: '22% 24%',
          }}
        >
          <img
            src={withBase('/screenshots/history.png')}
            alt=""
            className="w-full h-auto block"
          />
        </div>

        {/* Seamless top & bottom vignette back into #12151e */}
        <div
          className="absolute inset-0 pointer-events-none"
          style={{
            background:
              'linear-gradient(180deg, #12151e 0%, rgba(18,21,30,0.12) 26%, rgba(18,21,30,0.16) 66%, #12151e 100%), linear-gradient(90deg, rgba(18,21,30,0.45) 0%, transparent 16%, transparent 72%, #12151e 100%)',
          }}
        />
      </div>
    </section>
  )
}

/* ============================================================================
   SECTION 3 — Real Light-Mode Switcher Capture + Story Card (50/50 Bento)
   ============================================================================ */
export function SwitcherStoryRow() {
  return (
    <section
      className="split-row"
      aria-label="System Git, Askpass, and Worktrees"
    >
      {/* Left: Real Light-Mode Graph Repository Switcher screenshot */}
      <div
        className="bento-card relative min-h-[540px] flex items-center justify-center p-5 sm:p-8 lg:p-10 overflow-hidden"
        style={{
          background:
            'radial-gradient(90% 80% at 30% 15%, #ffffff 0%, #f1f3f7 55%, #e5e8f0 100%)',
        }}
      >
        <div className="w-full max-w-[660px] rounded-[14px] overflow-hidden shadow-[0_34px_76px_-20px_rgba(0,0,0,0.22),0_0_0_0.5px_rgba(0,0,0,0.1)]">
          <img
            src={withBase('/screenshots/switcher.png')}
            alt="Graph light theme showing the live Repository Switcher popover over the commit graph"
            className="w-full h-auto block"
          />
        </div>
      </div>

      {/* Right: Editorial Bento Card */}
      <div className="bento-card bento-inset flex flex-col justify-between gap-12">
        <div className="my-auto space-y-12 max-w-[540px]">
          <div className="run-in">
            <h2>
              Make every repository and worktree feel like one <code>⇧⌘O</code>{' '}
              away.
            </h2>{' '}
            <p>
              No sandbox, no bundled Git clone, no duplicate config. Graph runs
              your system <code>git</code> directly—so your SSH agent, hooks,
              signing keys, and credential helpers work out of the box.
            </p>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-2 gap-8">
            <div className="space-y-3">
              <MonoIcon
                name="lock"
                className="w-11 h-11 text-[var(--ink-body)]"
              />
              <h3 className="m-0 text-[14px] font-medium text-[var(--ink)] tracking-[-0.005em]">
                System Git &amp; Askpass
              </h3>
              <p className="m-0 text-[14px] leading-[1.45] text-[var(--ink-muted)]">
                A bundled native <code>graph-askpass</code> helper answers SSH
                passphrases and HTTPS tokens inline, with GitHub CLI and SSH
                agent discovery built in.
              </p>
            </div>

            <div className="space-y-3">
              <MonoIcon
                name="worktree"
                className="w-11 h-11 text-[var(--ink-body)]"
              />
              <h3 className="m-0 text-[14px] font-medium text-[var(--ink)] tracking-[-0.005em]">
                Worktrees, Submodules &amp; Tabs
              </h3>
              <p className="m-0 text-[14px] leading-[1.45] text-[var(--ink-muted)]">
                Switch native Git worktrees, browse nested submodules with
                gitlink diff cards, drag Liquid Glass tabs, and see upstream
                ahead/behind counts from silent auto-fetch.
              </p>
            </div>
          </div>
        </div>

        <p className="m-0 text-[13.5px] leading-relaxed text-[var(--ink-faint)] max-w-[500px]">
          Every surface follows one strict token catalogue—no opaque editor
          plates, only semantic Git colors.
        </p>
      </div>
    </section>
  )
}

/* ============================================================================
   SECTION 4 — Interactive Workflow Accordion + Real Screenshots on Dot-Grid
   ============================================================================ */
interface WorkflowStep {
  id: string
  title: string
  description: string
  codeHint: string
  image: string
  alt: string
  compact?: boolean
}

const WORKFLOW_STEPS: WorkflowStep[] = [
  {
    id: 'graph',
    title: 'Trace and search complex histories at 120 Hz.',
    description:
      'Commit rows render inside an AppKit NSTableView with CoreGraphics cells and O(1) row-height math. Search full history by message, author, SHA, path, dates, or pickaxe (-S/-G), and ⌘-click any two commits to compare.',
    codeHint: 'CommitGraphTableView · Full-History Search',
    image: withBase('/screenshots/history.png'),
    alt: 'Real Graph.app screenshot showing multi-lane colored commit graph',
  },
  {
    id: 'diff',
    title: 'Review diffs with blame, binary view, and word-level LCS.',
    description:
      'Switch between Side by Side, Blocks, and Unified modes with Tree-sitter syntax, inline blame gutters and prior-commit navigation, find-in-diff, visual image diffs, and dedicated gitlink cards for submodules.',
    codeHint: 'DiffParser + Blame + Tree-sitter',
    image: withBase('/screenshots/diff-window.png'),
    alt: 'Real Graph.app screenshot showing standalone side-by-side diff window with file history',
  },
  {
    id: 'hunk',
    title: 'Stage by file, hunk, or line—and rebase visually.',
    description:
      'Hover any hunk or line for glass actions that never shift layout height, discard or delete unstaged files with ⌘⌫, craft scoped stashes, and reorder history with an interactive rebase sheet.',
    codeHint: 'HunkPatch + InteractiveRebasePlan',
    image: withBase('/screenshots/changes.png'),
    alt: 'Real Graph.app screenshot showing Working Copy changes with inline hunk actions',
  },
  {
    id: 'merge',
    title: 'Resolve three-way merges and recover safely from reflog.',
    description:
      'Inspect Current HEAD (blue A) and Incoming (purple B) beside the live merged result and Base. Recover lost commits with a virtualized 500-row paged Reflog, dangling detection, and one-click undo.',
    codeHint: 'ConflictParser + Reflog Recovery',
    image: withBase('/screenshots/merge.png'),
    alt: 'Real Graph.app screenshot showing three-way merge conflict resolver',
  },
  {
    id: 'ai',
    title: 'Draft commits with local AI, Quick Commit, and graph CLI.',
    description:
      'Pipe staged diffs to OpenCode, Claude Code, Codex, Gemini CLI, or custom commands. Summon the floating Quick Commit panel via global shortcut, menu bar companion, or the bundled graph CLI with split commit groups.',
    codeHint: 'AIProvider + QuickCommit + graph CLI',
    image: withBase('/screenshots/settings-ai.png'),
    alt: 'Real Graph.app screenshot showing AI Commit Message Writer settings',
    compact: true,
  },
]

export function WorkflowCard() {
  // Default to the real 3-Way Merge Conflict Resolver so visitors see a flagship real screen immediately
  const [activeIdx, setActiveIdx] = useState(3)
  const step = WORKFLOW_STEPS[activeIdx]

  return (
    <section
      id="features"
      className="bento-card bento-card-dark dark-surface scroll-mt-20 grid grid-cols-1 lg:grid-cols-[minmax(0,0.82fr)_minmax(0,1.18fr)] min-h-[var(--row-h)]"
      aria-label="Core Git workflow and local AI"
    >
      {/* Left: Accordion */}
      <div className="bento-inset flex flex-col justify-between gap-10">
        <div className="space-y-8 my-auto max-w-[440px]">
          <h2 className="m-0 text-[clamp(26px,2.2vw,34px)] font-normal leading-[1.15] tracking-[-0.03em] text-[var(--ink)]">
            A Git workflow built for 120 Hz, diffs, and local AI
          </h2>

          <div className="space-y-3">
            {WORKFLOW_STEPS.map((item, idx) => {
              const open = idx === activeIdx
              return (
                <div key={item.id} className="text-left">
                  <button
                    type="button"
                    onClick={() => setActiveIdx(idx)}
                    aria-expanded={open}
                    className={`w-full flex items-start gap-2.5 text-left text-[15px] leading-[1.4] tracking-[-0.01em] transition-colors cursor-pointer ${
                      open
                        ? 'text-[var(--ink)] font-medium'
                        : 'text-[var(--ink-muted)] hover:text-[var(--ink-body)]'
                    }`}
                  >
                    <span
                      className={`mt-[5px] inline-block text-[10px] transition-transform duration-200 ${
                        open ? 'rotate-90 text-[var(--ink)]' : 'opacity-60'
                      }`}
                    >
                      ›
                    </span>
                    <span>{item.title}</span>
                  </button>

                  {open && (
                    <div className="pl-5 pt-2.5 pb-2 space-y-3">
                      <p className="m-0 text-[14px] leading-[1.5] text-[var(--ink-body)]">
                        {item.description}
                      </p>
                      <code className="inline-block px-2 py-0.5 rounded-[6px] bg-white/[0.06] text-[12px] text-[var(--ink)]">
                        {item.codeHint}
                      </code>
                    </div>
                  )}
                </div>
              )
            })}
          </div>

          <p className="m-0 pt-2 text-[14px] leading-[1.5] text-[var(--ink-muted)]">
            Pure Foundation logic in{' '}
            <code className="text-[var(--ink-body)]">Core/</code> powers every
            screen—fully unit-tested without launching a host UI.
          </p>

          <div className="flex flex-wrap items-center gap-2.5">
            <Link
              to="/changelog"
              className="btn-pill btn-pill-secondary btn-pill-sm"
            >
              Changelog →
            </Link>
          </div>
        </div>
      </div>

      {/* Right: Dot-Grid Stage displaying real Graph.app Retina screenshots */}
      <div className="dot-stage relative min-h-[460px] lg:min-h-full flex flex-col items-center justify-center p-6 sm:p-10 border-t lg:border-t-0 lg:border-l border-white/[0.06]">
        <div
          className={`w-full ${step.compact ? 'max-w-[440px]' : 'max-w-[740px]'} transition-all duration-300`}
        >
          <img
            key={step.image}
            src={step.image}
            alt={step.alt}
            className="real-shot"
          />
        </div>
      </div>
    </section>
  )
}
