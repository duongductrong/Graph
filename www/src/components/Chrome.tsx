import { useEffect, useState, type ReactNode } from 'react'
import { Link } from '@tanstack/react-router'
import { HeaderBrand } from '~/components/BrandMorph'
import { useDownloadModal } from '~/components/DownloadModal'
import { AppleIcon, GitHubIcon, GraphAppIcon } from '~/components/Icons'
import type { ReleaseMeta } from '~/lib/release'
import { OPEN_SOURCE, SPONSOR_LINKS } from '~/lib/sponsors'

export type ThemePreference = 'system' | 'light' | 'dark'
export type ResolvedTheme = 'light' | 'dark'

const THEME_STORAGE_KEY = 'graph-www-theme'
const THEME_COLORS: Record<ResolvedTheme, string> = {
  light: '#ffffff',
  dark: '#0f1117',
}

function readStoredPreference(): ThemePreference {
  try {
    const raw = localStorage.getItem(THEME_STORAGE_KEY)
    if (raw === 'light' || raw === 'dark' || raw === 'system') return raw
  } catch {
    // ignore storage quota / private mode
  }
  return 'system'
}

function resolveTheme(pref: ThemePreference): ResolvedTheme {
  if (pref === 'light' || pref === 'dark') return pref
  return window.matchMedia('(prefers-color-scheme: dark)').matches
    ? 'dark'
    : 'light'
}

function applyThemeToDocument(pref: ThemePreference): ResolvedTheme {
  const resolved = resolveTheme(pref)
  document.documentElement.dataset.theme = resolved
  document.documentElement.dataset.themePref = pref

  const color = THEME_COLORS[resolved]
  document.querySelectorAll('meta[name="theme-color"]').forEach((meta) => {
    meta.setAttribute('content', color)
    meta.removeAttribute('media')
  })
  return resolved
}

export function useThemeToggle() {
  const [preference, setPreference] = useState<ThemePreference>('system')
  const [theme, setResolvedTheme] = useState<ResolvedTheme>('light')

  useEffect(() => {
    const mql = window.matchMedia('(prefers-color-scheme: dark)')

    const sync = () => {
      const pref = readStoredPreference()
      const resolved = applyThemeToDocument(pref)
      setPreference(pref)
      setResolvedTheme(resolved)
    }

    sync()
    window.addEventListener('graph-theme-change', sync)
    window.addEventListener('storage', sync)
    mql.addEventListener('change', sync)
    return () => {
      window.removeEventListener('graph-theme-change', sync)
      window.removeEventListener('storage', sync)
      mql.removeEventListener('change', sync)
    }
  }, [])

  const setTheme = (next: ThemePreference) => {
    try {
      if (next === 'system') {
        localStorage.removeItem(THEME_STORAGE_KEY)
      } else {
        localStorage.setItem(THEME_STORAGE_KEY, next)
      }
    } catch {
      // ignore storage quota / private mode
    }
    const resolved = applyThemeToDocument(next)
    setPreference(next)
    setResolvedTheme(resolved)
    window.dispatchEvent(new Event('graph-theme-change'))
  }

  const toggle = () => {
    const order: ThemePreference[] = ['system', 'light', 'dark']
    const next = order[(order.indexOf(preference) + 1) % order.length]
    setTheme(next)
  }

  return { preference, theme, setTheme, toggle }
}

export function DownloadButton({
  meta,
  label = 'Download for macOS',
  size = 'default',
  className = '',
}: {
  meta: ReleaseMeta
  label?: string
  size?: 'default' | 'sm' | 'lg'
  className?: string
}) {
  const { openDownloadModal } = useDownloadModal()
  const sizeClass = size === 'sm' ? 'btn-sm' : size === 'lg' ? 'btn-lg' : ''

  return (
    <button
      type="button"
      onClick={() => openDownloadModal(meta)}
      className={`btn btn-primary ${sizeClass} ${className}`}
    >
      <AppleIcon className={size === 'sm' ? 'w-3 h-3.5' : 'w-3.5 h-4'} />
      <span>{label}</span>
    </button>
  )
}

function ThemeGlyph({ preference }: { preference: ThemePreference }) {
  if (preference === 'system') {
    return (
      <svg viewBox="0 0 16 16" fill="none" className="w-4 h-4" aria-hidden="true">
        <rect x="2" y="2.75" width="12" height="8.5" rx="1.75" stroke="currentColor" strokeWidth="1.35" />
        <path d="M5.75 13.25h4.5M8 11.25v2" stroke="currentColor" strokeWidth="1.35" strokeLinecap="round" />
      </svg>
    )
  }
  if (preference === 'light') {
    return (
      <svg viewBox="0 0 16 16" fill="none" className="w-4 h-4" aria-hidden="true">
        <circle cx="8" cy="8" r="3" stroke="currentColor" strokeWidth="1.35" />
        <path
          d="M8 1.8v1.4m0 9.6v1.4M1.8 8h1.4m9.6 0h1.4M3.6 3.6l1 1m6.8 6.8 1 1m0-8.8-1 1m-6.8 6.8-1 1"
          stroke="currentColor"
          strokeWidth="1.35"
          strokeLinecap="round"
        />
      </svg>
    )
  }
  return (
    <svg viewBox="0 0 16 16" fill="none" className="w-4 h-4" aria-hidden="true">
      <path
        d="M13.2 10.2A5.6 5.6 0 0 1 5.8 2.8a5.6 5.6 0 1 0 7.4 7.4Z"
        stroke="currentColor"
        strokeWidth="1.35"
        strokeLinejoin="round"
      />
    </svg>
  )
}

const NAV_LINKS = [
  { label: 'Features', hash: 'features' },
  { label: 'Workflow', hash: 'workflow' },
  { label: 'Open Source', hash: 'open-source' },
  { label: 'FAQ', hash: 'faq' },
] as const

export function TopNav({ meta }: { meta: ReleaseMeta; alwaysVisible?: boolean }) {
  const [floating, setFloating] = useState(false)
  const [menuOpen, setMenuOpen] = useState(false)
  const { preference, theme, toggle } = useThemeToggle()

  useEffect(() => {
    const onScroll = () => setFloating(window.scrollY > 8)
    onScroll()
    window.addEventListener('scroll', onScroll, { passive: true })
    return () => window.removeEventListener('scroll', onScroll)
  }, [])

  const themeLabel =
    preference === 'system' ? `System (${theme})` : preference === 'dark' ? 'Dark' : 'Light'

  return (
    <header className={`site-header ${floating || menuOpen ? 'is-floating' : ''}`}>
      <div className="site-header-bar flex-col !h-auto !items-stretch">
        <div className="flex h-[54px] items-center justify-between gap-2">
          <Link
            to="/"
            aria-label="Graph home"
            className="inline-flex items-center px-1 text-[var(--ink)] no-underline shrink-0 md:min-w-[150px]"
            onClick={() => setMenuOpen(false)}
          >
            <HeaderBrand />
          </Link>

          <nav className="hidden md:flex flex-1 items-center justify-center gap-0.5" aria-label="Primary">
            {NAV_LINKS.map((item) => (
              <Link key={item.hash} to="/" hash={item.hash} className="nav-link">
                {item.label}
              </Link>
            ))}
            <Link to="/docs" className="nav-link" activeProps={{ className: 'nav-link is-active' }}>
              Docs
            </Link>
            <Link to="/changelog" className="nav-link" activeProps={{ className: 'nav-link is-active' }}>
              Changelog
            </Link>
          </nav>

          <div className="flex items-center justify-end gap-1 shrink-0 md:min-w-[150px]">
            <a
              href={OPEN_SOURCE.repoUrl}
              target="_blank"
              rel="noreferrer"
              aria-label="Graph on GitHub"
              title="GitHub"
              className="icon-btn hidden sm:grid"
            >
              <GitHubIcon className="w-[17px] h-[17px]" />
            </a>
            <button
              type="button"
              onClick={toggle}
              aria-label={`Theme: ${themeLabel}. Click to cycle theme`}
              title={`Theme: ${themeLabel}`}
              className="icon-btn"
            >
              <ThemeGlyph preference={preference} />
            </button>
            <DownloadButton meta={meta} label="Download" size="sm" className="ml-1" />
            <button
              type="button"
              className="icon-btn md:hidden"
              aria-label={menuOpen ? 'Close menu' : 'Open menu'}
              aria-expanded={menuOpen}
              onClick={() => setMenuOpen((open) => !open)}
            >
              <svg viewBox="0 0 16 16" fill="none" className="w-4 h-4" aria-hidden="true">
                {menuOpen ? (
                  <path d="m4 4 8 8M12 4l-8 8" stroke="currentColor" strokeWidth="1.4" strokeLinecap="round" />
                ) : (
                  <path d="M2.5 5h11M2.5 11h11" stroke="currentColor" strokeWidth="1.4" strokeLinecap="round" />
                )}
              </svg>
            </button>
          </div>
        </div>

        {menuOpen && (
          <nav
            className="md:hidden flex flex-col gap-0.5 border-t border-[var(--rule)] py-2"
            aria-label="Mobile"
          >
            {NAV_LINKS.map((item) => (
              <Link
                key={item.hash}
                to="/"
                hash={item.hash}
                className="nav-link"
                onClick={() => setMenuOpen(false)}
              >
                {item.label}
              </Link>
            ))}
            <Link to="/docs" className="nav-link" onClick={() => setMenuOpen(false)}>
              Docs
            </Link>
            <Link to="/changelog" className="nav-link" onClick={() => setMenuOpen(false)}>
              Changelog
            </Link>
            <a href={OPEN_SOURCE.repoUrl} target="_blank" rel="noreferrer" className="nav-link">
              GitHub
            </a>
          </nav>
        )}
      </div>
    </header>
  )
}

function FooterColumn({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="flex min-w-0 flex-col gap-3">
      <p className="m-0 text-[12px] font-medium text-[var(--ink-faint)]">{label}</p>
      <ul className="m-0 p-0 list-none flex flex-col gap-2 text-[14px]">{children}</ul>
    </div>
  )
}

const footerLink =
  'text-[var(--ink-muted)] hover:text-[var(--ink)] transition-colors no-underline'

function ExternalItem({ href, children }: { href: string; children: ReactNode }) {
  return (
    <li>
      <a href={href} target="_blank" rel="noreferrer" className={footerLink}>
        {children}
      </a>
    </li>
  )
}

export function Footer({ meta }: { meta: ReleaseMeta }) {
  return (
    <footer className="w-full border-t border-[var(--rule)]">
      <div className="page-container py-12 md:py-16">
        <Link to="/" className="inline-flex items-center gap-2 text-[var(--ink)] no-underline">
          <GraphAppIcon size={22} />
          <span className="text-[16px] font-semibold tracking-[-0.02em]">Graph</span>
        </Link>
        <p className="mt-2 mb-0 text-[14px] text-[var(--ink-muted)]">
          The native, fast Git client for macOS.
        </p>

        <div className="mt-10 grid grid-cols-2 gap-x-12 gap-y-8 md:grid-cols-4">
          <FooterColumn label="Product">
            <li>
              <Link to="/" hash="features" className={footerLink}>
                Features
              </Link>
            </li>
            <li>
              <Link to="/" hash="workflow" className={footerLink}>
                Workflow
              </Link>
            </li>
            <li>
              <Link to="/docs" className={footerLink}>
                Docs
              </Link>
            </li>
            <li>
              <Link to="/changelog" className={footerLink}>
                Changelog
              </Link>
            </li>
            <li>
              <Link to="/" hash="faq" className={footerLink}>
                FAQ
              </Link>
            </li>
          </FooterColumn>
          <FooterColumn label="Open source">
            <ExternalItem href={OPEN_SOURCE.repoUrl}>GitHub</ExternalItem>
            <ExternalItem href={OPEN_SOURCE.issuesUrl}>Report an issue</ExternalItem>
            <ExternalItem href={OPEN_SOURCE.licenseUrl}>{OPEN_SOURCE.license} License</ExternalItem>
          </FooterColumn>
          <FooterColumn label="Support">
            <ExternalItem href={SPONSOR_LINKS.github}>GitHub Sponsors</ExternalItem>
            <ExternalItem href={SPONSOR_LINKS.kofi}>Ko-fi</ExternalItem>
            <ExternalItem href={SPONSOR_LINKS.paypal}>PayPal</ExternalItem>
          </FooterColumn>
          <FooterColumn label="Release">
            <li className="text-[var(--ink-muted)]">v{meta.version}</li>
            <li className="text-[var(--ink-muted)]">{meta.minMacOS}</li>
          </FooterColumn>
        </div>

        <div className="mt-12 pt-6 border-t border-[var(--rule)] flex flex-col sm:flex-row items-start sm:items-center justify-between gap-3">
          <p className="m-0 text-[12.5px] text-[var(--ink-faint)]">{meta.copyright}</p>
          <p className="m-0 text-[12.5px] text-[var(--ink-faint)]">
            Free and open source · Signed &amp; notarized for macOS
          </p>
        </div>
      </div>
    </footer>
  )
}
