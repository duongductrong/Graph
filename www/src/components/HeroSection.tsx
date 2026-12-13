import { useEffect, useState } from 'react'
import { Link } from '@tanstack/react-router'
import { DownloadButton, useThemeToggle } from '~/components/Chrome'
import { HeroBrand } from '~/components/BrandMorph'
import { GitHubIcon } from '~/components/Icons'
import { screenshot, type ScreenshotName } from '~/lib/screenshots'
import { OPEN_SOURCE } from '~/lib/sponsors'
import type { ReleaseMeta } from '~/lib/release'

export function HeroSection({ meta }: { meta: ReleaseMeta }) {
  return (
    <section
      className="flex max-w-4xl flex-col items-start gap-6 pt-28 pb-14 sm:pt-32 sm:pb-16 md:pt-40 md:pb-20"
      aria-label="Graph introduction"
    >
      <div className="flex flex-wrap items-center gap-3">
        <HeroBrand />
        <Link to="/changelog" className="chip chip-brand no-underline hover:opacity-85">
          <span className="dot-brand" />
          v{meta.version} is out
        </Link>
        <span className="chip chip-outline">Free &amp; open source</span>
      </div>

      <h1 className="hero-title">
        <span>The native, fast Git client for macOS. </span>
        <span className="muted">
          Read multi-lane commit graphs at 120 Hz, review diffs with blame, resolve
          three-way merges visually, and ship from Quick Commit with your own local AI.
        </span>
      </h1>

      <div className="flex flex-wrap items-center gap-3 pt-1">
        <DownloadButton meta={meta} size="lg" />
        <Link to="/changelog" className="btn btn-secondary btn-lg">
          What&apos;s new
        </Link>
        <a
          href={OPEN_SOURCE.repoUrl}
          target="_blank"
          rel="noreferrer"
          className="btn btn-outline btn-lg"
        >
          <GitHubIcon className="w-4 h-4" />
          <span>GitHub</span>
        </a>
      </div>

      <p className="m-0 text-[14px] text-[var(--ink-muted)]">
        Requires {meta.minMacOS}, with Liquid Glass on macOS 26. Free, {OPEN_SOURCE.license}{' '}
        licensed, and updated in-app with signed Sparkle releases.
      </p>
    </section>
  )
}

/* ============================================================================
   Showcase — real Graph.app captures on a bright sky stage, auto-advancing
   ============================================================================ */
interface Slide {
  id: string
  title: string
  description: string
  shot: ScreenshotName
  /** Has a light-theme capture that should follow the site theme */
  themed?: boolean
  /** Narrower frame for compact windows like Settings */
  compact?: boolean
  alt: string
}

const SLIDES: Slide[] = [
  {
    id: 'history',
    title: 'Commit Graph',
    description: 'Multi-lane history that scrolls at 120 Hz.',
    shot: 'history',
    themed: true,
    alt: 'Graph showing a multi-lane commit graph with the Liquid Glass toolbar',
  },
  {
    id: 'diff',
    title: 'Side-by-Side Diff',
    description: 'Blame, Tree-sitter syntax, and file history.',
    shot: 'diff-window',
    themed: true,
    alt: 'Graph side-by-side diff window with curved connector ribbons and file history',
  },
  {
    id: 'changes',
    title: 'Staging',
    description: 'Stage by file, hunk, or single line.',
    shot: 'changes',
    alt: 'Graph working copy staging view with inline hunk controls and commit composer',
  },
  {
    id: 'merge',
    title: '3-Way Merge',
    description: 'Ours, Result, and Theirs with Base in view.',
    shot: 'merge',
    alt: 'Graph three-way merge conflict resolver with Ours, Result, and Theirs panes',
  },
  {
    id: 'ai',
    title: 'Local AI',
    description: 'Commit messages from your own AI CLI.',
    shot: 'settings-ai',
    compact: true,
    alt: 'Graph AI commit message writer settings',
  },
]

const SLIDE_MS = 7000

export function ShowcaseCarousel() {
  const { theme } = useThemeToggle()
  const [index, setIndex] = useState(0)
  const [paused, setPaused] = useState(false)
  const [reducedMotion, setReducedMotion] = useState(false)

  useEffect(() => {
    const mql = window.matchMedia('(prefers-reduced-motion: reduce)')
    const sync = () => setReducedMotion(mql.matches)
    sync()
    mql.addEventListener('change', sync)
    return () => mql.removeEventListener('change', sync)
  }, [])

  const autoplay = !paused && !reducedMotion

  useEffect(() => {
    if (!autoplay) return
    const timer = window.setTimeout(() => setIndex((i) => (i + 1) % SLIDES.length), SLIDE_MS)
    return () => window.clearTimeout(timer)
  }, [index, autoplay])

  const slide = SLIDES[index]
  const src = screenshot(slide.shot, {
    theme: slide.themed && theme === 'light' ? 'light' : 'dark',
  })

  return (
    <section
      aria-label="Graph product tour"
      className="flex flex-col gap-6"
      onMouseEnter={() => setPaused(true)}
      onMouseLeave={() => setPaused(false)}
    >
      <div className="sky-stage px-4 pt-8 pb-0 sm:px-10 sm:pt-14 lg:px-16 lg:pt-16 flex items-end justify-center min-h-[280px] sm:min-h-[460px] lg:min-h-[640px]">
        <div
          className={`relative z-10 w-full ${slide.compact ? 'max-w-[760px] mb-10 sm:mb-16 self-center' : 'max-w-[1040px] -mb-px'}`}
        >
          <img
            key={src}
            src={src}
            alt={slide.alt}
            className={`real-shot shot-in ${slide.compact ? '' : 'rounded-b-none'}`}
          />
        </div>
      </div>

      <div
        role="tablist"
        aria-label="Graph workspace views"
        className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-5 gap-x-6 gap-y-5"
        style={{ '--slide-ms': `${SLIDE_MS}ms` } as React.CSSProperties}
      >
        {SLIDES.map((item, i) => {
          const active = i === index
          return (
            <button
              key={item.id}
              type="button"
              role="tab"
              aria-selected={active}
              onClick={() => setIndex(i)}
              className={`showcase-tab ${active ? 'is-active' : ''} ${active && !autoplay ? 'is-paused' : ''}`}
            >
              <span key={active ? `p-${index}` : 'idle'} className="progress" aria-hidden="true" />
              <span className="text-[14px] font-semibold tracking-[-0.01em]">{item.title}</span>
              <span className="text-[13px] leading-[1.45] text-[var(--ink-muted)]">
                {item.description}
              </span>
            </button>
          )
        })}
      </div>
    </section>
  )
}
