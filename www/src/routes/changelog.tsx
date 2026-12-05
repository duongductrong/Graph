import { createFileRoute, Link } from '@tanstack/react-router'
import { Footer, TopNav } from '~/components/Chrome'
import { BottomCta } from '~/components/ShowcaseBottom'
import { getReleaseMeta } from '~/lib/release'

export const Route = createFileRoute('/changelog')({
  loader: () => getReleaseMeta(),
  head: () => ({
    meta: [
      { title: 'Changelog — Graph for macOS' },
      {
        name: 'description',
        content: 'Release history and updates for Graph, the native macOS Git client.',
      },
    ],
  }),
  component: ChangelogPage,
})

function ChangelogPage() {
  const meta = Route.useLoaderData()

  return (
    <>
      <TopNav meta={meta} alwaysVisible />
      <main className="bento-page pt-[60px]">
        <section className="bento-card bento-inset space-y-6">
          <div className="flex items-center gap-3 font-mono text-[12px] text-[var(--ink-faint)]">
            <Link to="/" className="hover:text-[var(--ink)] no-underline">
              Graph
            </Link>
            <span>/</span>
            <span className="text-[var(--ink-body)]">Changelog</span>
          </div>

          <h1 className="m-0 text-[clamp(32px,3.2vw,48px)] font-normal leading-[1.08] tracking-[-0.036em]">
            <span className="text-[var(--ink)]">Changelog.</span>{' '}
            <span className="text-[var(--ink-2)]">
              Every release, shipped via signed Sparkle updates.
            </span>
          </h1>
        </section>

        {meta.changelogEntries.map((entry) => (
          <article
            key={entry.version}
            className="bento-card bento-inset grid grid-cols-1 lg:grid-cols-[240px_minmax(0,1fr)] gap-8"
          >
            <div className="space-y-2">
              <div className="inline-flex items-center gap-2 font-mono text-[14px] text-[var(--ink)]">
                <span className="w-2 h-2 rounded-full bg-[#1f87f2]" />
                <span>v{entry.version}</span>
              </div>
              <div className="font-mono text-[12.5px] text-[var(--ink-faint)]">
                {entry.date} · {meta.minMacOS}
              </div>
            </div>

            <div className="space-y-5 max-w-[680px]">
              <h2 className="m-0 text-[24px] font-normal tracking-[-0.02em] text-[var(--ink)]">
                {entry.title}
              </h2>
              <ul className="m-0 pl-5 space-y-3 text-[15px] leading-[1.55] text-[var(--ink-body)]">
                {entry.items.map((item) => (
                  <li key={item}>{item}</li>
                ))}
              </ul>
            </div>
          </article>
        ))}

        <BottomCta meta={meta} />
      </main>
      <Footer meta={meta} />
    </>
  )
}
