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
      <TopNav meta={meta} />
      <main className="page-container pb-20 sm:pb-24 md:pb-32">
        <section className="max-w-4xl pt-28 pb-12 sm:pt-32 md:pt-40 md:pb-16 flex flex-col gap-5">
          <div className="flex items-center gap-2 text-[13px] text-[var(--ink-faint)]">
            <Link to="/" className="hover:text-[var(--ink)] no-underline text-inherit">
              Graph
            </Link>
            <span>/</span>
            <span className="text-[var(--ink-body)]">Changelog</span>
          </div>
          <h1 className="hero-title">
            <span>Changelog. </span>
            <span className="muted">Every release, shipped via signed Sparkle updates.</span>
          </h1>
        </section>

        <div className="flex flex-col">
          {meta.changelogEntries.map((entry) => (
            <article
              key={entry.version}
              className="grid grid-cols-1 lg:grid-cols-[220px_minmax(0,1fr)] gap-6 lg:gap-12 py-10 border-t border-[var(--rule)]"
            >
              <div className="flex flex-col gap-2 lg:sticky lg:top-28 self-start">
                <span className="chip chip-brand self-start font-mono">
                  <span className="dot-brand" />v{entry.version}
                </span>
                <span className="text-[13px] text-[var(--ink-faint)]">
                  {entry.date} · {meta.minMacOS}
                </span>
              </div>

              <div className="max-w-[720px]">
                <h2 className="m-0 text-[24px] font-semibold tracking-[-0.025em] text-[var(--ink)]">
                  {entry.title}
                </h2>
                <ul className="mt-6 mb-0 p-0 list-none flex flex-col gap-4">
                  {entry.items.map((item) => (
                    <li key={item} className="flex gap-3 text-[15px] leading-[1.6] text-[var(--ink-muted)]">
                      <span className="mt-[9px] w-1.5 h-1.5 rounded-full bg-[var(--ink-faint)] shrink-0" aria-hidden="true" />
                      <span>{item}</span>
                    </li>
                  ))}
                </ul>
              </div>
            </article>
          ))}
        </div>

        <div className="mt-16">
          <BottomCta meta={meta} />
        </div>
      </main>
      <Footer meta={meta} />
    </>
  )
}
