import { Link, createFileRoute } from '@tanstack/react-router'
import { DocsHero } from '~/components/docs/DocsHero'
import { DOCS, DOCS_GROUPS, DOCS_UPDATED } from '~/lib/docs'

export const Route = createFileRoute('/docs/')({
  component: DocsIndexPage,
})

function DocsIndexPage() {
  return (
    <div className="max-w-[880px]">
      <DocsHero
        eyebrow="Documentation"
        title="Graph docs"
        description="Everything you need to install Graph, find your way around, and get the most out of its history, diffs, merges and Quick Commit."
        updated={DOCS_UPDATED}
      />

      <div className="flex flex-col gap-12">
        {DOCS_GROUPS.map((group) => (
          <section key={group} aria-labelledby={`group-${group}`}>
            <h2
              id={`group-${group}`}
              className="m-0 mb-4 text-[13px] font-medium text-[var(--ink-faint)]"
            >
              {group}
            </h2>
            <div className="grid gap-3 sm:grid-cols-2">
              {DOCS.filter((d) => d.group === group).map((d) => (
                <Link
                  key={d.slug}
                  to="/docs/$slug"
                  params={{ slug: d.slug }}
                  className="docs-card group"
                >
                  <span className="eyebrow">{d.eyebrow}</span>
                  <span className="mt-2 text-[16px] font-semibold tracking-[-0.015em] text-[var(--ink)]">
                    {d.title}
                  </span>
                  <span className="mt-1.5 text-[14px] leading-relaxed text-[var(--ink-muted)]">
                    {d.description}
                  </span>
                  <span className="mt-4 inline-flex items-center gap-1 text-[13px] font-medium text-[var(--ink)]">
                    Read more
                    <span aria-hidden className="transition-transform group-hover:translate-x-0.5">
                      →
                    </span>
                  </span>
                </Link>
              ))}
            </div>
          </section>
        ))}
      </div>
    </div>
  )
}
