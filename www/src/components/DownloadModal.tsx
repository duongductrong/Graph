import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useRef,
  useState,
  type ReactNode,
} from 'react'
import { Link } from '@tanstack/react-router'
import { useThemeToggle } from '~/components/Chrome'
import { withBase } from '~/lib/base'
import { GraphAppIcon } from '~/components/Icons'
import type { ReleaseMeta } from '~/lib/release'

interface DownloadModalContextValue {
  openDownloadModal: (meta: ReleaseMeta) => void
  closeDownloadModal: () => void
}

const DownloadModalContext = createContext<DownloadModalContextValue | null>(
  null,
)

export function useDownloadModal() {
  const ctx = useContext(DownloadModalContext)
  if (!ctx) {
    throw new Error(
      'useDownloadModal must be used inside <DownloadModalProvider>',
    )
  }
  return ctx
}

export function DownloadModalProvider({ children }: { children: ReactNode }) {
  const [activeMeta, setActiveMeta] = useState<ReleaseMeta | null>(null)
  const previousFocusRef = useRef<HTMLElement | null>(null)

  const openDownloadModal = useCallback((meta: ReleaseMeta) => {
    if (typeof document !== 'undefined') {
      previousFocusRef.current =
        document.activeElement instanceof HTMLElement
          ? document.activeElement
          : null
    }

    setActiveMeta(meta)

    if (
      !meta.comingSoon &&
      meta.downloadUrl &&
      meta.downloadUrl.startsWith('http') &&
      typeof document !== 'undefined'
    ) {
      const link = document.createElement('a')
      link.href = meta.downloadUrl
      link.rel = 'noreferrer'
      document.body.appendChild(link)
      link.click()
      link.remove()
    }
  }, [])

  const closeDownloadModal = useCallback(() => {
    setActiveMeta(null)
    const prev = previousFocusRef.current
    previousFocusRef.current = null
    if (prev && prev.isConnected) {
      requestAnimationFrame(() => prev.focus())
    }
  }, [])

  return (
    <DownloadModalContext.Provider
      value={{ openDownloadModal, closeDownloadModal }}
    >
      {children}
      {activeMeta ? (
        <DownloadModal meta={activeMeta} onClose={closeDownloadModal} />
      ) : null}
    </DownloadModalContext.Provider>
  )
}

function MiniWindowChrome({ title }: { title: string }) {
  return (
    <div className="flex items-center gap-1.5 px-2.5 py-2 border-b border-[var(--rule)]">
      <span className="w-2 h-2 rounded-full bg-[#ff5f57]" aria-hidden="true" />
      <span className="w-2 h-2 rounded-full bg-[#febc2e]" aria-hidden="true" />
      <span className="w-2 h-2 rounded-full bg-[#28c840]" aria-hidden="true" />
      <span className="flex-1 text-center text-[10px] font-medium text-[var(--ink-muted)] truncate pr-6">
        {title}
      </span>
    </div>
  )
}

function PointerCursor({ className = '' }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 18 22"
      fill="none"
      aria-hidden="true"
      className={className}
    >
      <path
        d="M2.2 1.8v15.4l4.1-3.8 2.8 6.1 2.4-1.1-2.8-6 5.3-.3L2.2 1.8Z"
        fill="#12151f"
        stroke="#ffffff"
        strokeWidth="1.5"
        strokeLinejoin="round"
      />
    </svg>
  )
}

function ApplicationsFolderIcon() {
  return (
    <svg
      viewBox="0 0 48 40"
      fill="none"
      aria-hidden="true"
      className="w-11 h-9 drop-shadow-[0_6px_12px_rgba(31,135,242,0.22)]"
    >
      <path
        d="M4 7.5A3.5 3.5 0 0 1 7.5 4h10.2c1.1 0 2.15.52 2.82 1.4l2.06 2.7c.38.5.97.8 1.6.8H40.5A3.5 3.5 0 0 1 44 12.4v20.1a3.5 3.5 0 0 1-3.5 3.5h-33A3.5 3.5 0 0 1 4 32.5v-25Z"
        fill="url(#appFolderGrad)"
      />
      <rect
        x="4"
        y="11"
        width="40"
        height="25"
        rx="3.5"
        fill="url(#appFolderFront)"
      />
      <path
        d="M24 18.5v9m0 0-3.2-3.2M24 27.5l3.2-3.2"
        stroke="rgba(12, 48, 96, 0.45)"
        strokeWidth="1.75"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
      <defs>
        <linearGradient id="appFolderGrad" x1="24" y1="4" x2="24" y2="36" gradientUnits="userSpaceOnUse">
          <stop stopColor="#6dc5ff" />
          <stop offset="1" stopColor="#3c9bf4" />
        </linearGradient>
        <linearGradient id="appFolderFront" x1="24" y1="11" x2="24" y2="36" gradientUnits="userSpaceOnUse">
          <stop stopColor="#8ed4ff" />
          <stop offset="1" stopColor="#56aef8" />
        </linearGradient>
      </defs>
    </svg>
  )
}

function DownloadModal({
  meta,
  onClose,
}: {
  meta: ReleaseMeta
  onClose: () => void
}) {
  const { theme } = useThemeToggle()
  const closeBtnRef = useRef<HTMLButtonElement | null>(null)
  const isDark = theme === 'dark'

  useEffect(() => {
    const prevOverflow = document.body.style.overflow
    document.body.style.overflow = 'hidden'
    closeBtnRef.current?.focus()

    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.preventDefault()
        onClose()
      }
    }
    window.addEventListener('keydown', onKeyDown)

    return () => {
      document.body.style.overflow = prevOverflow
      window.removeEventListener('keydown', onKeyDown)
    }
  }, [onClose])

  return (
    <div
      className="download-modal-backdrop"
      role="dialog"
      aria-modal="true"
      aria-labelledby="download-modal-title"
      onMouseDown={(e) => {
        if (e.target === e.currentTarget) {
          onClose()
        }
      }}
    >
      <div className="download-modal-surface">
        {/* Header */}
        <div className="px-6 sm:px-9 pt-6 sm:pt-8 pb-6">
          <div className="flex items-center justify-between gap-4 mb-3">
            <div className="inline-flex items-center gap-2 text-[13px] font-medium text-[var(--ink-muted)]">
              {meta.comingSoon ? (
                <>
                  <span
                    className="w-2 h-2 rounded-full bg-amber-500 shrink-0"
                    aria-hidden="true"
                  />
                  <span>Coming soon</span>
                </>
              ) : (
                <>
                  <span
                    className="w-2 h-2 rounded-full bg-emerald-500 shrink-0"
                    aria-hidden="true"
                  />
                  <span>Download started</span>
                </>
              )}
            </div>

            <button
              ref={closeBtnRef}
              type="button"
              onClick={onClose}
              aria-label="Close download modal"
              className="w-8 h-8 rounded-full grid place-items-center text-[var(--ink-muted)] hover:text-[var(--ink)] hover:bg-[color-mix(in_srgb,var(--ink)_7%,transparent)] transition-colors border-0 bg-transparent cursor-pointer"
            >
              <svg
                viewBox="0 0 16 16"
                fill="none"
                className="w-4 h-4"
                aria-hidden="true"
              >
                <path
                  d="M4 4l8 8M12 4l-8 8"
                  stroke="currentColor"
                  strokeWidth="1.5"
                  strokeLinecap="round"
                />
              </svg>
            </button>
          </div>

          <h2
            id="download-modal-title"
            className="m-0 text-[clamp(24px,2.8vw,34px)] font-medium tracking-[-0.032em] leading-[1.12] text-[var(--ink)]"
          >
            Install Graph on your Mac
          </h2>

          <p className="mt-2.5 mb-0 text-[14.5px] leading-[1.55] text-[var(--ink-body)] max-w-[660px]">
            {meta.comingSoon ? (
              <>
                <span className="font-medium text-[var(--ink)]">
                  Graph {meta.version} for {meta.minMacOS} (Universal)
                </span>
                <span className="mx-2 text-[var(--ink-faint)]">·</span>
                <span className="inline-flex items-center gap-1.5 px-2 py-0.5 rounded-full text-[12px] font-medium bg-amber-500/12 text-amber-700 dark:text-amber-300 align-baseline">
                  Coming soon
                </span>
                <span className="mx-2 text-[var(--ink-faint)]">·</span>
                <span>
                  Public signed <code>.dmg</code> builds are not distributed yet.
                  Once Graph ships, installation will take these three steps.
                </span>
              </>
            ) : (
              <>
                <span className="font-medium text-[var(--ink)]">
                  Graph {meta.version} for {meta.minMacOS} (Universal)
                </span>
                <span className="mx-2 text-[var(--ink-faint)]">·</span>
                <span>
                  When the download finishes, follow these three steps. If it
                  did not start,{' '}
                  <a
                    href={meta.downloadUrl}
                    target="_blank"
                    rel="noreferrer"
                    className="text-[var(--ink)] underline underline-offset-3 hover:opacity-80"
                  >
                    download Graph again (.dmg)
                  </a>
                  .
                </span>
              </>
            )}
          </p>
        </div>

        {/* 3-Step Visual Grid */}
        <div className="grid grid-cols-1 md:grid-cols-3 border-y border-[var(--rule)] divide-y md:divide-y-0 md:divide-x divide-[var(--rule)]">
          {/* STEP 1 */}
          <div className="flex flex-col">
            <div className="download-step-stage h-[196px] flex flex-col items-center justify-center px-5 py-4">
              <div className="mac-mini-window w-full max-w-[216px]">
                <MiniWindowChrome title={`Graph-v${meta.version}`} />
                <div className="px-4 py-4 flex items-center justify-center gap-3.5">
                  <div className="relative">
                    <GraphAppIcon size={44} />
                    <PointerCursor className="w-3.5 h-4 absolute -right-1.5 -bottom-1.5" />
                  </div>
                  <svg
                    viewBox="0 0 20 12"
                    fill="none"
                    className="w-4 h-3 text-[var(--ink-faint)] shrink-0"
                    aria-hidden="true"
                  >
                    <path
                      d="M2 6h15m0 0-3.5-3.5M17 6l-3.5 3.5"
                      stroke="currentColor"
                      strokeWidth="1.4"
                      strokeLinecap="round"
                      strokeLinejoin="round"
                    />
                  </svg>
                  <div className="flex flex-col items-center gap-1">
                    <ApplicationsFolderIcon />
                    <span className="text-[9.5px] text-[var(--ink-muted)] leading-none">
                      Applications
                    </span>
                  </div>
                </div>
              </div>
              <div className="mt-3 px-2.5 py-1 rounded-[6px] bg-[var(--ink)] text-[var(--paper)] font-mono text-[11px] tracking-[-0.01em] shadow-xs">
                Graph-v{meta.version}.dmg
              </div>
            </div>

            <div className="px-6 sm:px-7 py-6 space-y-2">
              <div className="font-mono text-[11px] tracking-[0.08em] uppercase text-[var(--ink-faint)]">
                Step 1
              </div>
              <h3 className="m-0 text-[16px] font-medium tracking-[-0.015em] text-[var(--ink)]">
                Drag to Applications
              </h3>
              <p className="m-0 text-[13.5px] leading-[1.5] text-[var(--ink-muted)]">
                Open the downloaded <code>.dmg</code> disk image and drag{' '}
                <code>Graph.app</code> into your <code>/Applications</code>{' '}
                folder.
              </p>
            </div>
          </div>

          {/* STEP 2 */}
          <div className="flex flex-col">
            <div className="download-step-stage h-[196px] flex flex-col items-center justify-center px-5 py-4">
              <div className="mac-mini-window w-full max-w-[216px]">
                <MiniWindowChrome title="Applications" />
                <div className="px-4 py-4 flex items-center justify-center gap-3.5">
                  <img
                    src={withBase(isDark ? '/dock/safari-dark.png' : '/dock/safari-light.png')}
                    alt=""
                    width={36}
                    height={36}
                    className="w-9 h-9 opacity-45 select-none"
                  />

                  <div className="relative flex flex-col items-center">
                    <div className="relative">
                      <GraphAppIcon size={44} />
                      <PointerCursor className="w-3.5 h-4 absolute -right-1.5 -bottom-1.5" />
                    </div>
                    <span className="mt-1.5 px-2 py-0.5 rounded-[5px] bg-[#0022ff] text-white text-[9.5px] font-medium leading-none shadow-xs">
                      Graph
                    </span>
                  </div>

                  <img
                    src={withBase(isDark ? '/dock/settings-dark.png' : '/dock/settings-light.png')}
                    alt=""
                    width={36}
                    height={36}
                    className="w-9 h-9 opacity-45 select-none"
                  />
                </div>
              </div>
            </div>

            <div className="px-6 sm:px-7 py-6 space-y-2">
              <div className="font-mono text-[11px] tracking-[0.08em] uppercase text-[var(--ink-faint)]">
                Step 2
              </div>
              <h3 className="m-0 text-[16px] font-medium tracking-[-0.015em] text-[var(--ink)]">
                Launch from Applications
              </h3>
              <p className="m-0 text-[13.5px] leading-[1.5] text-[var(--ink-muted)]">
                Open Graph from Applications or Spotlight (⌘Space). Click
                &ldquo;Open&rdquo; when prompted by macOS Gatekeeper.
              </p>
            </div>
          </div>

          {/* STEP 3 */}
          <div className="flex flex-col">
            <div className="download-step-stage h-[196px] flex flex-col items-center justify-center px-5 py-4">
              <div className="mac-mini-window w-full max-w-[216px]">
                <MiniWindowChrome title="Graph" />
                <div className="px-3.5 py-3.5 space-y-2">
                  <div className="font-mono text-[9px] tracking-[0.08em] uppercase text-[var(--ink-faint)]">
                    System Git · Ready
                  </div>
                  <div className="flex items-center justify-between gap-2 px-2.5 py-2 rounded-[8px] border border-[var(--rule)] bg-[var(--pane)]">
                    <div className="flex items-center gap-2 min-w-0">
                      <GraphAppIcon size={20} />
                      <span className="font-mono text-[11px] font-medium text-[var(--ink)] truncate">
                        ~/Developer/Graph
                      </span>
                    </div>
                    <span className="shrink-0 w-7 h-4 rounded-full bg-[#0022ff] p-0.5 flex items-center justify-end">
                      <span className="w-3 h-3 rounded-full bg-white shadow-xs" />
                    </span>
                  </div>
                  <div className="flex items-center justify-between gap-2 px-2.5 py-1.5 rounded-[8px] opacity-40">
                    <div className="flex items-center gap-2">
                      <span className="w-4 h-4 rounded-[4px] bg-[color-mix(in_srgb,var(--ink)_14%,transparent)]" />
                      <span className="w-16 h-2 rounded-full bg-[color-mix(in_srgb,var(--ink)_14%,transparent)]" />
                    </div>
                    <span className="w-6 h-3.5 rounded-full bg-[color-mix(in_srgb,var(--ink)_14%,transparent)]" />
                  </div>
                </div>
              </div>
            </div>

            <div className="px-6 sm:px-7 py-6 space-y-2">
              <div className="font-mono text-[11px] tracking-[0.08em] uppercase text-[var(--ink-faint)]">
                Step 3
              </div>
              <h3 className="m-0 text-[16px] font-medium tracking-[-0.015em] text-[var(--ink)]">
                Open a Repository
              </h3>
              <p className="m-0 text-[13.5px] leading-[1.5] text-[var(--ink-muted)]">
                Open any local Git repository or clone a remote. Graph uses your
                system git, SSH keys, and hooks automatically.
              </p>
            </div>
          </div>
        </div>

        {/* Footer */}
        <div className="px-6 sm:px-9 py-5 flex flex-col sm:flex-row sm:items-center justify-between gap-4">
          <div className="space-y-1.5 text-[13px] text-[var(--ink-muted)]">
            <p className="m-0">
              Native macOS app with signed Sparkle updates. Graph keeps itself
              up to date when a new version ships.
            </p>
            <div className="flex flex-wrap items-center gap-2">
              {meta.comingSoon ? (
                <span className="inline-flex items-center gap-1.5 px-2.5 py-0.5 rounded-full font-mono text-[11.5px] bg-[color-mix(in_srgb,var(--ink)_6%,transparent)] text-[var(--ink)]">
                  <span
                    className="w-1.5 h-1.5 rounded-full bg-amber-500"
                    aria-hidden="true"
                  />
                  Distribution coming soon
                </span>
              ) : (
                <span>
                  Bundled CLI:{' '}
                  <code className="px-1.5 py-0.5 rounded bg-[color-mix(in_srgb,var(--ink)_6%,transparent)] text-[var(--ink)] text-[12px]">
                    graph open
                  </code>
                </span>
              )}
              <span className="text-[var(--ink-faint)]">·</span>
              <Link
                to="/changelog"
                onClick={onClose}
                className="text-[var(--ink)] underline underline-offset-3 hover:opacity-80"
              >
                View changelog
              </Link>
            </div>
          </div>

          <button
            type="button"
            onClick={onClose}
            className="h-10 px-6 rounded-full bg-[var(--ink)] text-[var(--paper)] text-[14px] font-medium hover:opacity-88 transition-opacity border-0 cursor-pointer shrink-0 self-start sm:self-auto"
          >
            Got it
          </button>
        </div>
      </div>
    </div>
  )
}
