import { Link, createRouter } from '@tanstack/react-router'
import { routeTree } from './routeTree.gen'

export function getRouter() {
  return createRouter({
    routeTree,
    defaultPreload: 'intent',
    scrollRestoration: true,
    defaultNotFoundComponent: () => (
      <main className="min-h-screen flex flex-col items-center justify-center gap-4 px-6 text-center">
        <p className="font-mono text-xs tracking-widest uppercase text-[var(--ink-muted)]">
          404
        </p>
        <h1 className="text-3xl tracking-[-0.03em] text-[var(--ink)]">
          Page not found.
        </h1>
        <Link to="/" className="btn-pill btn-pill-secondary mt-2">
          Back to Graph
        </Link>
      </main>
    ),
  })
}

declare module '@tanstack/react-router' {
  interface Register {
    router: ReturnType<typeof getRouter>
  }
}
