import { useEffect, type ReactNode } from 'react'
import {
  HeadContent,
  Outlet,
  Scripts,
  createRootRoute,
  useRouterState,
} from '@tanstack/react-router'
import { DownloadModalProvider } from '~/components/DownloadModal'
import { withBase } from '~/lib/base'
import appCss from '~/styles/app.css?url'

export const Route = createRootRoute({
  head: () => ({
    meta: [
      { charSet: 'utf-8' },
      { name: 'viewport', content: 'width=device-width, initial-scale=1' },
      { title: 'Graph — The native macOS Git client' },
      {
        name: 'description',
        content:
          'Graph is a free, open-source native Git client for macOS 14+ and Liquid Glass on macOS 26. 120 Hz commit graphs, full-history search, blame, reflog recovery, submodules, 3-way merge, Quick Commit, and local AI.',
      },
      { name: 'theme-color', content: '#ffffff', media: '(prefers-color-scheme: light)' },
      { name: 'theme-color', content: '#141822', media: '(prefers-color-scheme: dark)' },
      { property: 'og:title', content: 'Graph — The native macOS Git client' },
      {
        property: 'og:description',
        content:
          'Free, open-source native macOS Git client. 120 Hz commit graphs, side-by-side diffs with blame & Tree-sitter, reflog recovery, submodules, 3-way merge, Quick Commit, and local AI.',
      },
      { property: 'og:type', content: 'website' },
      { property: 'og:image', content: 'https://atcharm.com/graph/og-image.png' },
      { property: 'og:image:type', content: 'image/png' },
      { property: 'og:image:width', content: '1200' },
      { property: 'og:image:height', content: '630' },
      {
        property: 'og:image:alt',
        content:
          'Graph — The native, fast Git client for macOS showing a multi-lane commit graph over an electric cobalt Liquid Glass backdrop',
      },
      { name: 'twitter:card', content: 'summary_large_image' },
      { name: 'twitter:title', content: 'Graph — The native macOS Git client' },
      {
        name: 'twitter:description',
        content:
          'Free, open-source native macOS Git client with 120 Hz commit graphs, side-by-side diffs, blame, reflog recovery, submodules, 3-way merge, Quick Commit, and local AI.',
      },
      { name: 'twitter:image', content: 'https://atcharm.com/graph/og-image.png' },
    ],
    links: [
      { rel: 'icon', type: 'image/svg+xml', href: withBase('/favicon.svg') },
      { rel: 'preconnect', href: 'https://fonts.googleapis.com' },
      {
        rel: 'preconnect',
        href: 'https://fonts.gstatic.com',
        crossOrigin: 'anonymous',
      },
      {
        rel: 'stylesheet',
        href: 'https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600&family=JetBrains+Mono:wght@400;500;600&display=swap',
      },
      { rel: 'stylesheet', href: appCss },
    ],
  }),
  component: RootComponent,
})

function RootComponent() {
  const pathname = useRouterState({ select: (s) => s.location.pathname })

  useEffect(() => {
    window.scrollTo({ top: 0, behavior: 'instant' as ScrollBehavior })
  }, [pathname])

  return (
    <RootDocument>
      <DownloadModalProvider>
        <Outlet />
      </DownloadModalProvider>
    </RootDocument>
  )
}

const THEME_INIT_SCRIPT = `(function(){try{var k='graph-www-theme',p=localStorage.getItem(k);if(p!=='light'&&p!=='dark'&&p!=='system')p='system';var d=p==='dark'||(p==='system'&&window.matchMedia('(prefers-color-scheme: dark)').matches);var r=d?'dark':'light';document.documentElement.dataset.theme=r;document.documentElement.dataset.themePref=p;var c=d?'#141822':'#ffffff';document.querySelectorAll('meta[name="theme-color"]').forEach(function(m){m.setAttribute('content',c);m.removeAttribute('media');});}catch(e){}})();`

function RootDocument({ children }: Readonly<{ children: ReactNode }>) {
  return (
    <html lang="en" suppressHydrationWarning>
      <head>
        <HeadContent />
        <script dangerouslySetInnerHTML={{ __html: THEME_INIT_SCRIPT }} />
      </head>
      <body>
        {children}
        <Scripts />
      </body>
    </html>
  )
}
