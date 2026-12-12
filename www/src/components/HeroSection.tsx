import { useState } from 'react'
import {
  DownloadButton,
  useThemeToggle,
  type ThemePreference,
} from '~/components/Chrome'
import { GitHubIcon, GraphAppIcon } from '~/components/Icons'
import { withBase } from '~/lib/base'
import { screenshot } from '~/lib/screenshots'
import { OPEN_SOURCE } from '~/lib/sponsors'
import type { ReleaseMeta } from '~/lib/release'

type HeroView = 'history' | 'diff' | 'changes' | 'merge'

const HERO_VIEWS: Array<{ id: HeroView; label: string }> = [
  { id: 'history', label: 'Commit Graph' },
  { id: 'diff', label: 'Side-by-Side Diff' },
  { id: 'changes', label: 'Changes' },
  { id: 'merge', label: '3-Way Merge' },
]

const THEME_OPTIONS: Array<{ id: ThemePreference; label: string }> = [
  { id: 'system', label: 'System' },
  { id: 'light', label: 'Light' },
  { id: 'dark', label: 'Dark' },
]

export function HeroSection({ meta }: { meta: ReleaseMeta }) {
  const { preference, theme, setTheme } = useThemeToggle()
  const [view, setView] = useState<HeroView>('history')
  const isDark = theme === 'dark'

  const activeShot = (() => {
    switch (view) {
      case 'history':
        return {
          src: screenshot('history', { theme: isDark ? 'dark' : 'light' }),
          alt: 'Graph native macOS Git client showing multi-lane Commit Graph and Liquid Glass toolbar',
        }
      case 'diff':
        return {
          src: screenshot('diff-window', { theme: isDark ? 'dark' : 'light' }),
          alt: 'Graph Side-by-Side Diff Window with curved connector ribbons and File History',
        }
      case 'changes':
        return {
          src: screenshot('changes'),
          alt: 'Graph Working Copy staging view with inline hunk controls and AI commit composer',
        }
      case 'merge':
        return {
          src: screenshot('merge'),
          alt: 'Graph Three-Way Merge Conflict Resolver with Ours, Result, and Theirs panes',
        }
    }
  })()

  return (
    <section className="hero-grid" aria-label="Graph introduction">
      {/* Left Bento: Brand Pitch & Actions */}
      <div className="bento-card px-[clamp(24px,3.2vw,46px)] py-[clamp(24px,4vw,52px)] flex flex-col justify-between gap-10">
        <div className="flex items-center justify-between gap-2 text-[12px] font-mono text-[var(--ink-faint)]">
          <span className="inline-flex items-center gap-2 whitespace-nowrap">
            <span className="w-1.5 h-1.5 rounded-full bg-[#0022ff]" />
            v{meta.version} · {meta.minMacOS}
          </span>

          <div
            role="radiogroup"
            aria-label="Theme preference"
            className="inline-flex items-center p-0.5 rounded-full bg-[color-mix(in_srgb,var(--ink)_7%,transparent)] text-[11px] font-sans"
          >
            {THEME_OPTIONS.map((opt) => {
              const active = preference === opt.id
              return (
                <button
                  key={opt.id}
                  type="button"
                  role="radio"
                  aria-checked={active}
                  onClick={() => setTheme(opt.id)}
                  className={`px-2 py-0.5 rounded-full transition-colors cursor-pointer ${
                    active
                      ? 'bg-[var(--paper)] text-[var(--ink)] shadow-xs font-medium'
                      : 'text-[var(--ink-muted)] hover:text-[var(--ink)]'
                  }`}
                >
                  {opt.label}
                </button>
              )
            })}
          </div>
        </div>

        <div className="mt-auto flex flex-col items-start">
          <GraphAppIcon size={64} className="mb-7" />

          <h1 className="m-0 text-[clamp(32px,2.85vw,44px)] font-normal leading-[1.06] tracking-[-0.036em]">
            <span className="block text-[var(--ink)]">Meet Graph.</span>
            <span className="block text-[var(--ink-2)]">
              The native, fast
              <br />
              Git client.
            </span>
          </h1>

          <div className="mt-8 flex flex-wrap items-center gap-2.5">
            <DownloadButton meta={meta} label="Download" />
            <a
              href={OPEN_SOURCE.repoUrl}
              target="_blank"
              rel="noreferrer"
              className="btn-pill btn-pill-secondary"
            >
              <GitHubIcon className="w-[17px] h-[17px]" />
              <span>GitHub</span>
            </a>
          </div>

          <div className="mt-8 flex items-center gap-x-3 text-[12px] text-[var(--ink-faint)] whitespace-nowrap">
            <span className="inline-flex items-center gap-1.5">
              <svg
                viewBox="0 0 16 16"
                fill="currentColor"
                className="w-3.5 h-3.5 opacity-80"
                aria-hidden="true"
              >
                <path d="M11.18 8.43c-.02-1.64 1.34-2.43 1.4-2.47-.76-1.12-1.95-1.27-2.37-1.29-1-.1-1.97.6-2.48.6-.52 0-1.31-.58-2.16-.57-1.11.02-2.13.65-2.7 1.64-1.16 2.01-.3 4.98.82 6.61.55.8 1.2 1.7 2.06 1.67.83-.03 1.15-.54 2.15-.54 1 0 1.29.54 2.16.52.89-.02 1.46-.81 2-1.61.63-.92.89-1.82.9-1.87-.02-.01-1.76-.68-1.78-2.69ZM9.56 3.6c.46-.56.77-1.33.68-2.1-.66.03-1.46.44-1.93 1-.42.49-.79 1.28-.69 2.03.74.06 1.49-.37 1.94-.93Z" />
              </svg>
              <span>macOS 14+</span>
            </span>
            <span className="opacity-35">·</span>
            <span>Open Source</span>
            <span className="opacity-35">·</span>
            <span>120 Hz</span>
          </div>
        </div>
      </div>

      {/* Right Bento: Full-Scale macOS Desktop Showcase (Uncropped Window + Liquid Glass Dock) */}
      <div className="bento-card wallpaper-stage hero-desktop-panel flex flex-col justify-between p-6 sm:p-8 lg:p-10">
        <div className="wallpaper-layer" />

        {/* Subtle sweeping optical Liquid Glass wave arcs in Graph cobalt/ice */}
        <svg
          viewBox="0 0 1200 900"
          fill="none"
          preserveAspectRatio="none"
          aria-hidden="true"
          className="absolute inset-0 w-full h-full pointer-events-none opacity-45"
        >
          <defs>
            <linearGradient id="gw1" x1="0" y1="0" x2="1" y2="1">
              <stop offset="0%" stopColor="#d8f0ff" stopOpacity="0.55" />
              <stop offset="55%" stopColor="#3c82ff" stopOpacity="0.18" />
              <stop offset="100%" stopColor="#0022ff" stopOpacity="0" />
            </linearGradient>
            <linearGradient id="gw2" x1="1" y1="0" x2="0" y2="1">
              <stop offset="0%" stopColor="#9cd6ff" stopOpacity="0.45" />
              <stop offset="60%" stopColor="#0022ff" stopOpacity="0.2" />
              <stop offset="100%" stopColor="#001266" stopOpacity="0" />
            </linearGradient>
          </defs>
          <path
            d="M-60 220 C 260 60, 760 340, 1260 120 L 1260 -40 L -60 -40 Z"
            fill="url(#gw1)"
          />
          <path
            d="M-60 760 C 320 550, 820 820, 1260 560 L 1260 940 L -60 940 Z"
            fill="url(#gw2)"
          />
        </svg>

        {/* Quiet Floating View Switcher Pill (Glass) */}
        <div className="relative z-10 flex justify-center">
          <div
            role="tablist"
            aria-label="Graph workspace views"
            className="inline-flex flex-wrap items-center justify-center gap-1 p-1 rounded-full bg-white/15 backdrop-blur-xl ring-1 ring-white/25 shadow-[0_8px_24px_-6px_rgba(3,14,62,0.28)]"
          >
            {HERO_VIEWS.map((item) => {
              const active = view === item.id
              return (
                <button
                  key={item.id}
                  type="button"
                  role="tab"
                  aria-selected={active}
                  onClick={() => setView(item.id)}
                  className={`px-3.5 py-1 rounded-full text-[12px] tracking-[-0.01em] transition-all cursor-pointer ${
                    active
                      ? 'bg-white text-[#11151d] font-medium shadow-xs'
                      : 'text-white/85 hover:text-white hover:bg-white/10'
                  }`}
                >
                  {item.label}
                </button>
              )
            })}
          </div>
        </div>

        {/* Full-Scale, Uncropped Retina Graph.app Window */}
        <div className="relative z-10 my-auto py-5 w-full max-w-[880px] mx-auto">
          <img
            key={activeShot.src}
            src={activeShot.src}
            alt={activeShot.alt}
            className="real-shot"
          />
        </div>

        {/* Authentic macOS 26 Liquid Glass Dock */}
        <div className="relative z-10 flex items-center justify-center">
          <div className="mac-dock" aria-hidden="true">
            <div className="dock-item">
              <img
                src={withBase(isDark ? '/dock/finder-dark.png' : '/dock/finder-light.png')}
                alt=""
                width={44}
                height={44}
                className="w-11 h-11 drop-shadow-[0_4px_8px_rgba(0,0,0,0.22)]"
              />
              <span className="dock-dot" />
            </div>

            <div className="dock-item">
              <img
                src={withBase(isDark ? '/dock/safari-dark.png' : '/dock/safari-light.png')}
                alt=""
                width={44}
                height={44}
                className="w-11 h-11 drop-shadow-[0_4px_8px_rgba(0,0,0,0.22)]"
              />
              <span className="dock-dot" />
            </div>

            <div className="dock-item">
              <GraphAppIcon size={44} />
              <span className="dock-dot" />
            </div>

            <div className="dock-item">
              <img
                src={withBase(isDark ? '/dock/settings-dark.png' : '/dock/settings-light.png')}
                alt=""
                width={44}
                height={44}
                className="w-11 h-11 drop-shadow-[0_4px_8px_rgba(0,0,0,0.22)]"
              />
            </div>

            <div className="dock-divider" />

            <div className="dock-item">
              <img
                src={withBase('/dock/trash.png')}
                alt=""
                width={42}
                height={42}
                className="w-[42px] h-[42px] drop-shadow-[0_4px_8px_rgba(0,0,0,0.2)]"
              />
            </div>
          </div>
        </div>
      </div>
    </section>
  )
}
