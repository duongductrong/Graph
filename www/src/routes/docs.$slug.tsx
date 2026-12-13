import { createFileRoute, notFound } from '@tanstack/react-router'
import { DocsHero } from '~/components/docs/DocsHero'
import { DocsPager } from '~/components/docs/DocsNav'
import { DOCS_UPDATED, getDoc } from '~/lib/docs'

export const Route = createFileRoute('/docs/$slug')({
  loader: ({ params }) => {
    const doc = getDoc(params.slug)
    if (!doc) throw notFound()
    return { slug: doc.slug }
  },
  head: ({ params }) => {
    const doc = getDoc(params.slug)
    if (!doc) return { meta: [{ title: 'Not found — Graph Docs' }] }
    return {
      meta: [
        { title: `${doc.title} — Graph Docs` },
        { name: 'description', content: doc.description },
      ],
    }
  },
  component: DocPageView,
})

function DocPageView() {
  const { slug } = Route.useLoaderData()
  const doc = getDoc(slug)!
  const { Body } = doc

  return (
    <article className="max-w-[760px]">
      <DocsHero
        eyebrow={doc.eyebrow}
        title={doc.title}
        description={doc.description}
        updated={DOCS_UPDATED}
      />
      <div className="docs-prose">
        <Body />
      </div>
      <DocsPager current={doc} />
    </article>
  )
}
