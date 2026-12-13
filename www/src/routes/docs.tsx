import { Outlet, createFileRoute } from '@tanstack/react-router'
import { Footer, TopNav } from '~/components/Chrome'
import { DocsSidebar } from '~/components/docs/DocsNav'
import { getReleaseMeta } from '~/lib/release'

export const Route = createFileRoute('/docs')({
  loader: () => getReleaseMeta(),
  head: () => ({
    meta: [
      { title: 'Docs — Graph for macOS' },
      {
        name: 'description',
        content:
          'Guides and reference for Graph, the native macOS Git client: install, history, diffs, merge, Quick Commit, AI commit messages, shortcuts and settings.',
      },
    ],
  }),
  component: DocsLayout,
})

function DocsLayout() {
  const meta = Route.useLoaderData()

  return (
    <>
      <TopNav meta={meta} />
      <div className="page-container">
        <div className="flex flex-col lg:flex-row lg:items-stretch lg:gap-14 xl:gap-20">
          <DocsSidebar />
          <main className="min-w-0 flex-1 pt-10 lg:pt-36 pb-20 sm:pb-24 md:pb-32">
            <Outlet />
          </main>
        </div>
      </div>
      <Footer meta={meta} />
    </>
  )
}
