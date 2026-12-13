import { DownloadButton } from '~/components/Chrome'
import { ArrowUpRightIcon, GitHubIcon, HeartIcon, KofiIcon } from '~/components/Icons'
import { HomeSection } from '~/components/ShowcaseTop'
import type { ReleaseMeta } from '~/lib/release'
import { OPEN_SOURCE, SPONSORS, SPONSOR_LINKS } from '~/lib/sponsors'

const INCLUDED = [
  'Commit graph & full-history search',
  'Side-by-side diff & blame',
  'Staging by file, hunk, or line',
  '3-way merge resolver',
  'Visual interactive rebase',
  'Reflog recovery & one-click undo',
  'Worktrees & submodules',
  'Local AI commits & Quick Commit',
  'graph CLI & menu bar companion',
  'Signed Sparkle updates',
]

function Check() {
  return (
    <svg viewBox="0 0 16 16" fill="none" className="w-4 h-4 mt-[3px] shrink-0 text-[var(--brand)]" aria-hidden="true">
      <path d="m3.5 8.5 3 3 6-7" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  )
}

export function OpenSourceSection({ meta }: { meta: ReleaseMeta }) {
  return (
    <HomeSection
      id="open-source"
      label="Open source and sponsors"
      title="Every Git workflow, free and open source."
      description="No license key, no subscription, no telemetry. Explore the source, build it yourself, or sponsor ongoing development."
    >
      <div className="grid grid-cols-1 lg:grid-cols-[minmax(0,1.25fr)_minmax(0,0.75fr)] gap-4">
        <article className="card card-outline p-6 sm:p-9 flex flex-col gap-8">
          <div className="flex flex-wrap items-start justify-between gap-4">
            <div>
              <p className="eyebrow">
                <span className="dot-brand" />
                Graph for macOS
              </p>
              <p className="mt-3 mb-0 flex items-baseline gap-2">
                <span className="text-[44px] font-semibold tracking-[-0.04em] leading-none text-[var(--ink)]">
                  Free
                </span>
                <span className="text-[14px] text-[var(--ink-muted)]">forever</span>
              </p>
            </div>
            <span className="chip chip-outline font-mono">{OPEN_SOURCE.license}</span>
          </div>

          <ul className="m-0 p-0 list-none grid grid-cols-1 sm:grid-cols-2 gap-x-8 gap-y-3">
            {INCLUDED.map((item) => (
              <li key={item} className="flex gap-2.5 text-[14.5px] leading-[1.5] text-[var(--ink-body)]">
                <Check />
                <span>{item}</span>
              </li>
            ))}
          </ul>

          <div className="mt-auto flex flex-wrap items-center gap-3">
            <DownloadButton meta={meta} />
            <a href={OPEN_SOURCE.repoUrl} target="_blank" rel="noreferrer" className="btn btn-outline">
              <GitHubIcon className="w-4 h-4" />
              <span>View source</span>
            </a>
          </div>
        </article>

        <article className="card p-6 sm:p-9 flex flex-col gap-6">
          <div>
            <p className="eyebrow">
              <HeartIcon className="w-3.5 h-3.5 text-[#f472b6]" />
              Supporter
            </p>
            <h3 className="mt-3 mb-0 text-[22px] font-semibold tracking-[-0.025em] text-[var(--ink)]">
              Sponsor development
            </h3>
            <p className="mt-2 mb-0 text-[14.5px] leading-[1.55] text-[var(--ink-muted)]">
              Help keep Graph free, signed, and notarized on macOS—and fund the next release.
            </p>
          </div>

          {SPONSORS.length > 0 && (
            <div className="flex flex-wrap items-center gap-4">
              {SPONSORS.map((sponsor) => (
                <a
                  key={sponsor.id}
                  href={sponsor.href}
                  target="_blank"
                  rel="noreferrer"
                  title={sponsor.description ?? sponsor.name}
                  className="inline-flex items-center opacity-75 hover:opacity-100 transition-opacity"
                >
                  <img src={sponsor.logo} alt={sponsor.name} className="h-5 w-auto object-contain" />
                </a>
              ))}
            </div>
          )}

          <div className="mt-auto flex flex-col gap-2.5">
            <a href={SPONSOR_LINKS.github} target="_blank" rel="noreferrer" className="btn btn-primary w-full">
              <HeartIcon className="w-4 h-4 text-[#f472b6]" />
              <span>GitHub Sponsors</span>
            </a>
            <div className="grid grid-cols-2 gap-2.5">
              <a href={SPONSOR_LINKS.kofi} target="_blank" rel="noreferrer" className="btn btn-outline">
                <KofiIcon className="w-4 h-4 text-[#ff5e5b]" />
                <span>Ko-fi</span>
              </a>
              <a href={SPONSOR_LINKS.paypal} target="_blank" rel="noreferrer" className="btn btn-outline">
                <span>PayPal</span>
                <ArrowUpRightIcon className="w-3 h-3" />
              </a>
            </div>
          </div>
        </article>
      </div>
    </HomeSection>
  )
}

/* ============================================================================
   FAQ
   ============================================================================ */
export function FaqSection({ meta }: { meta: ReleaseMeta }) {
  const faqs = [
    {
      q: 'Is Graph really free?',
      a: `Yes. Graph is free and open source under the ${OPEN_SOURCE.license} license. There is no license key, no subscription, and no telemetry.`,
    },
    {
      q: 'Which macOS versions are supported?',
      a: `Graph requires ${meta.minMacOS}. On macOS 26 it adopts Liquid Glass; on earlier versions it falls back to native materials.`,
    },
    {
      q: 'Does Graph bundle its own Git?',
      a: 'No. Graph runs the git already installed on your Mac, with no sandbox—so your SSH agent, hooks, signing keys, and credential helpers behave exactly as they do in your terminal.',
    },
    {
      q: 'Does my code leave my Mac when I use AI commit messages?',
      a: 'Graph has no cloud proxy. It pipes staged diffs to the AI CLI you choose—Claude Code, Codex, Gemini CLI, OpenCode, or a custom command—so data handling follows that tool.',
    },
    {
      q: 'How do I install and update Graph?',
      a: 'Download the signed DMG, drag Graph into Applications, and open it. New versions arrive automatically through signed Sparkle in-app updates.',
    },
    {
      q: 'Can I commit without opening the full app?',
      a: 'Yes. Quick Commit opens from a global shortcut, the menu bar companion, or the bundled graph CLI (graph quick, graph commit, graph open).',
    },
  ]

  return (
    <section
      id="faq"
      aria-labelledby="faq-title"
      className="scroll-mt-28 grid grid-cols-1 gap-10 lg:grid-cols-[minmax(0,0.72fr)_minmax(0,1.28fr)] lg:gap-16"
    >
      <div className="flex flex-col items-start lg:sticky lg:top-28 self-start">
        <p className="eyebrow">FAQ</p>
        <h2
          id="faq-title"
          className="mt-4 mb-0 max-w-[520px] text-[32px] sm:text-[38px] leading-[1.1] font-semibold tracking-[-0.035em] text-[var(--ink)]"
        >
          Frequently asked questions.
        </h2>
        <p className="mt-5 mb-0 max-w-[420px] text-[16px] leading-[1.55] text-[var(--ink-muted)]">
          Can&apos;t find what you&apos;re looking for?{' '}
          <a href={OPEN_SOURCE.issuesUrl} target="_blank" rel="noreferrer" className="text-link">
            Open an issue on GitHub
          </a>
          .
        </p>
      </div>

      <div className="flex flex-col gap-2">
        {faqs.map((faq) => (
          <details key={faq.q} className="faq-item">
            <summary>
              <span>{faq.q}</span>
              <span className="plus-mark" aria-hidden="true">
                +
              </span>
            </summary>
            <p className="faq-answer">{faq.a}</p>
          </details>
        ))}
      </div>
    </section>
  )
}
