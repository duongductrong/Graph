import { useDownloadModal } from '~/components/DownloadModal'
import { ArrowDownIcon, GraphAppIcon, MonoIcon } from '~/components/Icons'
import type { ReleaseMeta } from '~/lib/release'

const FEATURES = [
  { icon: 'sparkles' as const, title: 'Local AI commit agents', desc: 'Messages and split suggestions from Claude Code, Codex, and other local CLIs.' },
  { icon: 'terminal' as const, title: 'Quick Commit & companion', desc: 'Commit from anywhere with a global shortcut, the menu bar, or graph quick.' },
  { icon: 'git' as const, title: '3-way merge resolver', desc: 'Resolve conflicts across Ours, Result, and Theirs with Base in view.' },
  { icon: 'layers' as const, title: 'Visual interactive rebase', desc: 'Reorder, squash, reword, and drop commits without a todo file.' },
  { icon: 'worktree' as const, title: 'Git worktrees', desc: 'Work on several branches at once in parallel checkouts.' },
  { icon: 'history' as const, title: 'Branch & commit compare', desc: 'Diff any two branches, tags, or commits in one window.' },
]

const CORE = ['Commit graph', 'Diff & blame', 'Staging by line', 'Branches & stashes', 'Reflog recovery', 'Submodules', 'Multi-tab workspace', 'graph open']

export function OpenSourceSection({ meta }: { meta: ReleaseMeta }) {
  const { openDownloadModal } = useDownloadModal()

  return (
    <section id="open-source" className="open-source-row scroll-mt-[84px]" aria-label="Open source">
      <div className="bento-card bento-card-deep dark-surface open-source-intro">
        <div className="bento-inset relative flex flex-col h-full gap-10">
          <div className="flex items-center gap-3.5">
            <GraphAppIcon size={44} />
            <div className="leading-tight">
              <p className="m-0 text-[15px] font-medium tracking-[-0.02em] text-[var(--ink)]">Graph</p>
              <p className="m-0 font-mono text-[12px] text-[var(--ink-muted)]">BSD 3-Clause · Open source</p>
            </div>
          </div>

          <div className="run-in">
            <h2>Every Git workflow, open to everyone.</h2>
            <p>Use every feature without a license key or account. Explore the code, build it yourself, and help shape what comes next.</p>
          </div>

          <div className="mt-auto flex flex-wrap items-center gap-2.5">
            <button type="button" onClick={() => openDownloadModal(meta)} className="btn-pill btn-pill-sm border-0">
              <ArrowDownIcon className="w-3.5 h-3.5" />
              {meta.comingSoon ? 'Release coming soon' : 'Download Graph'}
            </button>
            <a href="https://github.com/duongductrong/Graph" target="_blank" rel="noreferrer" className="btn-pill btn-pill-sm btn-pill-secondary">
              View source
            </a>
          </div>
        </div>
      </div>

      <div className="bento-card open-source-features">
        <div className="bento-inset flex flex-col h-full gap-[clamp(40px,4.5vw,64px)]">
          <div className="run-in max-w-[640px]">
            <h2>Built for the full Git workflow.</h2>
            <p>From reviewing a diff to resolving a merge, the complete app is available in the open-source build.</p>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-2 gap-x-8 gap-y-8">
            {FEATURES.map((feature) => (
              <div key={feature.title} className="flex gap-4">
                <MonoIcon name={feature.icon} className="w-9 h-9 shrink-0 text-[var(--ink-body)]" />
                <div className="space-y-1">
                  <h3 className="m-0 text-[15px] font-medium tracking-[-0.015em] text-[var(--ink)]">{feature.title}</h3>
                  <p className="m-0 text-[14px] leading-[1.42] text-[var(--ink-muted)]">{feature.desc}</p>
                </div>
              </div>
            ))}
          </div>

          <div className="mt-auto pt-6 space-y-3" style={{ borderTop: '1px solid var(--rule)' }}>
            <p className="m-0 font-mono text-[12px] uppercase tracking-[0.06em] text-[var(--ink-faint)]">Included in Graph</p>
            <div className="flex flex-wrap gap-2">
              {CORE.map((item) => <span key={item} className="btn-pill-outline">{item}</span>)}
            </div>
          </div>
        </div>
      </div>
    </section>
  )
}
