import { useEffect, useState } from 'react'
import { Link } from '@tanstack/react-router'
import { useDownloadModal } from '~/components/DownloadModal'
import { ArrowDownIcon, GitHubIcon, GraphMark } from '~/components/Icons'
import { withBase } from '~/lib/base'
import type { ReleaseMeta } from '~/lib/release'
import { OPEN_SOURCE, SPONSOR_LINKS } from '~/lib/sponsors'

export type ThemePreference = 'system' | 'light' | 'dark'
export type ResolvedTheme = 'light' | 'dark'

const THEME_STORAGE_KEY = 'graph-www-theme'
const THEME_COLORS: Record<ResolvedTheme, string> = {
  light: '#ffffff',
  dark: '#141822',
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
  href,
  meta,
  label = 'Download',
  className = '',
}: {
  href?: string
  meta?: ReleaseMeta
  label?: string
  className?: string
}) {
  const { openDownloadModal } = useDownloadModal()

  if (meta) {
    return (
      <button
        type="button"
        onClick={() => openDownloadModal(meta)}
        className={`btn-download border-0 ${className}`}
      >
        <span className="dl-icon-wrap">
          <ArrowDownIcon className="w-[17px] h-[17px]" />
        </span>
        <span>{label}</span>
      </button>
    )
  }

  const targetHref = href ?? withBase('/changelog')
  const external = targetHref.startsWith('http')
  return (
    <a
      href={targetHref}
      target={external ? '_blank' : undefined}
      rel={external ? 'noreferrer' : undefined}
      className={`btn-download ${className}`}
    >
      <span className="dl-icon-wrap">
        <ArrowDownIcon className="w-[17px] h-[17px]" />
      </span>
      <span>{label}</span>
    </a>
  )
}

export function TopNav({
  meta,
  alwaysVisible = false,
}: {
  meta: ReleaseMeta
  alwaysVisible?: boolean
}) {
  const [scrolledPastHero, setScrolledPastHero] = useState(alwaysVisible)
  const { preference, theme, toggle } = useThemeToggle()
  const { openDownloadModal } = useDownloadModal()

  useEffect(() => {
    if (alwaysVisible) {
      setScrolledPastHero(true)
      return
    }
    const onScroll = () => {
      setScrolledPastHero(window.scrollY > Math.min(window.innerHeight * 0.72, 640))
    }
    onScroll()
    window.addEventListener('scroll', onScroll, { passive: true })
    return () => window.removeEventListener('scroll', onScroll)
  }, [alwaysVisible])

  return (
    <header
      className={`graph-nav ${
        alwaysVisible
          ? 'graph-nav-static'
          : scrolledPastHero
            ? 'is-visible'
            : ''
      }`}
    >
      <div className="graph-nav-pill">
        <Link
          to="/"
          className="inline-flex items-center gap-2 pr-1 text-[var(--ink)] no-underline hover:opacity-85 transition-opacity shrink-0"
        >
          <GraphMark className="w-[18px] h-[18px] brand-mark" />
          <span className="text-[15px] font-medium tracking-[-0.025em]">
            Graph
          </span>
        </Link>

        <span
          className="hidden sm:block w-px h-4 shrink-0"
          style={{ background: 'var(--rule)' }}
          aria-hidden="true"
        />

        <nav className="flex items-center gap-0.5 sm:gap-1" aria-label="Primary">
          <Link
            to="/"
            hash="features"
            className="hidden sm:inline-flex graph-nav-link"
          >
            Features
          </Link>
          <Link
            to="/"
            hash="open-source"
            className="hidden sm:inline-flex graph-nav-link"
          >
            Open Source
          </Link>
          <Link
            to="/changelog"
            className="inline-flex graph-nav-link"
            activeProps={{ className: 'inline-flex graph-nav-link is-active' }}
          >
            Changelog
          </Link>
        </nav>

        <span
          className="hidden sm:block w-px h-4 shrink-0"
          style={{ background: 'var(--rule)' }}
          aria-hidden="true"
        />

        <div className="flex items-center gap-1.5 shrink-0">
          <a
            href={OPEN_SOURCE.repoUrl}
            target="_blank"
            rel="noreferrer"
            aria-label="Graph on GitHub"
            title="GitHub"
            className="w-8 h-8 rounded-full grid place-items-center text-[var(--ink-body)] hover:text-[var(--ink)] hover:bg-[color-mix(in_srgb,var(--ink)_7%,transparent)] transition-colors"
          >
            <GitHubIcon className="w-4 h-4" />
          </a>
          <button
            type="button"
            onClick={toggle}
            aria-label={`Theme: ${preference} (${theme}). Click to cycle theme`}
            title={`Theme: ${preference === 'system' ? `System (${theme})` : preference === 'dark' ? 'Dark' : 'Light'}`}
            className="w-8 h-8 rounded-full grid place-items-center text-[var(--ink-body)] hover:text-[var(--ink)] hover:bg-[color-mix(in_srgb,var(--ink)_7%,transparent)] transition-colors cursor-pointer"
          >
            {preference === 'system' ? (
              <svg viewBox="0 0 16 16" fill="none" className="w-4 h-4" aria-hidden="true">
                <rect
                  x="2"
                  y="2.75"
                  width="12"
                  height="8.5"
                  rx="1.75"
                  stroke="currentColor"
                  strokeWidth="1.35"
                />
                <path
                  d="M5.75 13.25h4.5M8 11.25v2"
                  stroke="currentColor"
                  strokeWidth="1.35"
                  strokeLinecap="round"
                />
              </svg>
            ) : preference === 'light' ? (
              <svg viewBox="0 0 16 16" fill="none" className="w-4 h-4" aria-hidden="true">
                <circle cx="8" cy="8" r="3" stroke="currentColor" strokeWidth="1.35" />
                <path
                  d="M8 1.8v1.4m0 9.6v1.4M1.8 8h1.4m9.6 0h1.4M3.6 3.6l1 1m6.8 6.8 1 1m0-8.8-1 1m-6.8 6.8-1 1"
                  stroke="currentColor"
                  strokeWidth="1.35"
                  strokeLinecap="round"
                />
              </svg>
            ) : (
              <svg viewBox="0 0 16 16" fill="none" className="w-4 h-4" aria-hidden="true">
                <path
                  d="M13.2 10.2A5.6 5.6 0 0 1 5.8 2.8a5.6 5.6 0 1 0 7.4 7.4Z"
                  stroke="currentColor"
                  strokeWidth="1.35"
                  strokeLinejoin="round"
                />
              </svg>
            )}
          </button>
          <button
            type="button"
            onClick={() => openDownloadModal(meta)}
            className="btn-pill-nav border-0 cursor-pointer"
          >
            <ArrowDownIcon className="w-3.5 h-3.5" />
            <span>Download</span>
          </button>
        </div>
      </div>
    </header>
  )
}

export function Footer({ meta }: { meta: ReleaseMeta }) {
  return (
    <footer className="px-[clamp(18px,4.4vw,65px)] pt-4 pb-10 flex flex-col sm:flex-row items-start sm:items-center gap-5 sm:gap-6">
      <Link
        to="/"
        className="inline-flex items-center gap-2 text-[var(--ink)] no-underline shrink-0"
      >
        <GraphMark className="w-[15px] h-[15px] brand-mark" />
        <span className="text-[16px] font-medium tracking-[-0.03em] italic">
          Graph
        </span>
      </Link>

      <div
        className="hidden sm:block flex-1 h-px"
        style={{ background: 'var(--rule)' }}
        aria-hidden="true"
      />

      <div className="flex flex-wrap items-center gap-x-5 gap-y-2 font-mono text-[13px] text-[var(--ink-muted)]">
        <Link
          to="/changelog"
          className="hover:text-[var(--ink)] transition-colors no-underline"
        >
          Changelog
        </Link>
        <a
          href={OPEN_SOURCE.repoUrl}
          target="_blank"
          rel="noreferrer"
          className="hover:text-[var(--ink)] transition-colors no-underline"
        >
          GitHub
        </a>
        <a
          href={OPEN_SOURCE.licenseUrl}
          target="_blank"
          rel="noreferrer"
          className="hover:text-[var(--ink)] transition-colors no-underline"
        >
          License
        </a>
        <a
          href={SPONSOR_LINKS.github}
          target="_blank"
          rel="noreferrer"
          className="hover:text-[var(--ink)] transition-colors no-underline"
        >
          Sponsor
        </a>
        <a
          href={SPONSOR_LINKS.kofi}
          target="_blank"
          rel="noreferrer"
          className="hover:text-[var(--ink)] transition-colors no-underline"
        >
          Ko-fi
        </a>
        <span className="text-[var(--ink-faint)]">{meta.copyright}</span>
      </div>
    </footer>
  )
}
