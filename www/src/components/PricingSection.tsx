import { useDownloadModal } from '~/components/DownloadModal'
import { ArrowDownIcon, GraphAppIcon, MonoIcon } from '~/components/Icons'
import type { ReleaseMeta } from '~/lib/release'

/**
 * Polar checkout link for the one-time Graph Pro license. Set
 * `VITE_GRAPH_CHECKOUT_URL` at build time (same value as the app's
 * `GRAPH_POLAR_CHECKOUT_URL`); without it the buy button is hidden and the
 * trial download stays the only call to action.
 */
const CHECKOUT_URL = (import.meta.env.VITE_GRAPH_CHECKOUT_URL as string | undefined)?.trim() ?? ''

/** Mirrors `GraphEntitlement.shippedProFeatures` in the app. */
const PRO_FEATURES = [
  {
    icon: 'sparkles' as const,
    title: 'Local AI commit agents',
    desc: 'Messages and split suggestions from Claude Code, Codex, and other local CLIs.',
  },
  {
    icon: 'terminal' as const,
    title: 'Quick Commit & companion',
    desc: 'Commit from anywhere with a global shortcut, the menu bar, or graph quick.',
  },
  {
    icon: 'git' as const,
    title: '3-way merge resolver',
    desc: 'Resolve conflicts across Ours, Result, and Theirs with Base in view.',
  },
  {
    icon: 'layers' as const,
    title: 'Visual interactive rebase',
    desc: 'Reorder, squash, reword, and drop commits without a todo file.',
  },
  {
    icon: 'worktree' as const,
    title: 'Git worktrees',
    desc: 'Work on several branches at once in parallel checkouts.',
  },
  {
    icon: 'history' as const,
    title: 'Branch & commit compare',
    desc: 'Diff any two branches, tags, or commits in one window.',
  },
]

const LICENSE_TERMS = [
  'Pay once. No subscription, no renewal.',
  'Activate on 2 Macs, move it whenever you switch machines.',
  'Works offline for 30 days between check-ins.',
  '14-day trial of every Pro feature, no card required.',
]

const FREE_CORE = [
  'Commit graph',
  'Diff & blame',
  'Staging by line',
  'Branches & stashes',
  'Reflog recovery',
  'Submodules',
  'Multi-tab workspace',
  'graph open',
]

function CheckIcon({ className = '' }: { className?: string }) {
  return (
    <svg viewBox="0 0 16 16" fill="none" className={className} aria-hidden="true">
      <path
        d="M3.5 8.4 6.6 11.4 12.5 4.8"
        stroke="currentColor"
        strokeWidth="1.5"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  )
}

export function PricingSection({ meta }: { meta: ReleaseMeta }) {
  const { openDownloadModal } = useDownloadModal()

  return (
    <section
      id="pricing"
      className="pricing-row scroll-mt-[84px]"
      aria-label="Pricing"
    >
      {/* Left: the one license, priced */}
      <div className="bento-card bento-card-deep dark-surface pricing-license">
        <div
          className="absolute inset-0 pointer-events-none"
          aria-hidden="true"
          style={{
            background:
              'radial-gradient(60% 52% at 82% 8%, rgba(52, 126, 245, 0.2) 0%, rgba(140, 92, 242, 0.07) 46%, transparent 78%)',
          }}
        />

        <div className="bento-inset relative flex flex-col h-full gap-10">
          <div className="flex items-center justify-between gap-4">
            <div className="flex items-center gap-3.5">
              <GraphAppIcon size={44} />
              <div className="leading-tight">
                <p className="m-0 text-[15px] font-medium tracking-[-0.02em] text-[var(--ink)]">
                  Graph Pro
                </p>
                <p className="m-0 font-mono text-[12px] text-[var(--ink-muted)]">
                  Lifetime license
                </p>
              </div>
            </div>
            <span className="btn-pill-outline font-mono text-[12px]">2 Macs</span>
          </div>

          <div>
            <div className="flex items-start gap-1 text-[var(--ink)]">
              <span className="text-[clamp(28px,2.6vw,38px)] font-normal leading-none mt-[0.32em] tracking-[-0.03em]">
                $
              </span>
              <span className="text-[clamp(84px,9vw,132px)] font-normal leading-[0.86] tracking-[-0.06em]">
                4.99
              </span>
            </div>
            <p className="mt-4 mb-0 font-mono text-[13px] text-[var(--ink-muted)]">
              One-time payment · USD · plus local tax
            </p>
          </div>

          <ul className="m-0 p-0 list-none space-y-3.5">
            {LICENSE_TERMS.map((term) => (
              <li
                key={term}
                className="flex items-start gap-3 text-[15px] leading-[1.4] tracking-[-0.01em] text-[var(--ink-body)]"
              >
                <CheckIcon className="w-4 h-4 mt-[3px] shrink-0 text-[#6f9bff]" />
                <span>{term}</span>
              </li>
            ))}
          </ul>

          <div className="mt-auto flex flex-wrap items-center gap-2.5">
            {CHECKOUT_URL ? (
              <a
                href={CHECKOUT_URL}
                target="_blank"
                rel="noreferrer"
                className="btn-pill btn-pill-sm pricing-buy"
              >
                Buy Graph Pro — $4.99
              </a>
            ) : null}
            <button
              type="button"
              onClick={() => openDownloadModal(meta)}
              className="btn-pill btn-pill-sm btn-pill-secondary border-0"
            >
              <ArrowDownIcon className="w-3.5 h-3.5" />
              Start free trial
            </button>
          </div>
        </div>
      </div>

      {/* Right: what Pro unlocks + what stays free */}
      <div className="bento-card pricing-benefits">
        <div className="bento-inset flex flex-col h-full gap-[clamp(40px,4.5vw,64px)]">
          <div className="run-in max-w-[640px]">
            <h2>One license, every Pro tool.</h2>{' '}
            <p>
              Graph is free for everyday Git. Pro unlocks the heavy-lifting
              workflows—and every Pro feature we ship later lands in the same
              license.
            </p>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-2 gap-x-8 gap-y-8">
            {PRO_FEATURES.map((feature) => (
              <div key={feature.title} className="flex gap-4">
                <MonoIcon
                  name={feature.icon}
                  className="w-9 h-9 shrink-0 text-[var(--ink-body)]"
                />
                <div className="space-y-1">
                  <h3 className="m-0 text-[15px] font-medium tracking-[-0.015em] text-[var(--ink)]">
                    {feature.title}
                  </h3>
                  <p className="m-0 text-[14px] leading-[1.42] text-[var(--ink-muted)]">
                    {feature.desc}
                  </p>
                </div>
              </div>
            ))}
          </div>

          <div
            className="mt-auto pt-6 space-y-3"
            style={{ borderTop: '1px solid var(--rule)' }}
          >
            <p className="m-0 font-mono text-[12px] uppercase tracking-[0.06em] text-[var(--ink-faint)]">
              Always free
            </p>
            <div className="flex flex-wrap gap-2">
              {FREE_CORE.map((item) => (
                <span key={item} className="btn-pill-outline">
                  {item}
                </span>
              ))}
            </div>
          </div>
        </div>
      </div>
    </section>
  )
}
