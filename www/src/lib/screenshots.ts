import { withBase } from '~/lib/base'

/**
 * Real Graph.app captures live in `public/screenshots/`.
 *
 * Captures from the current macOS release use the bare name (`history.png`).
 * When macOS moves on, the old set is kept and renamed with an `-os<N>`
 * suffix (`history-os26.png`) so a page can still show a specific release.
 * Light variants add `-light` before the suffix (`history-light-os26.png`).
 *
 * To adopt a new macOS: rename the current files to `-os<CURRENT_OS>`,
 * drop the new captures in under the bare names, add the old version to
 * `ARCHIVED_OS`, and bump `CURRENT_OS`.
 */
export const CURRENT_OS = 27

export const ARCHIVED_OS = [26] as const

export type ScreenshotOS = typeof CURRENT_OS | (typeof ARCHIVED_OS)[number]

export type ScreenshotName =
  | 'history'
  | 'switcher'
  | 'changes'
  | 'diff-window'
  | 'merge'
  | 'settings-ai'
  | 'settings-diff'
  | 'design-system'

/** Shots that also exist in a light-theme capture. */
const LIGHT_VARIANTS: ReadonlySet<ScreenshotName> = new Set([
  'history',
  'diff-window',
])

export type ScreenshotTheme = 'dark' | 'light'

export function screenshot(
  name: ScreenshotName,
  options: { os?: ScreenshotOS; theme?: ScreenshotTheme } = {},
): string {
  const { os = CURRENT_OS, theme = 'dark' } = options
  const light = theme === 'light' && LIGHT_VARIANTS.has(name) ? '-light' : ''
  const suffix = os === CURRENT_OS ? '' : `-os${os}`
  return withBase(`/screenshots/${name}${light}${suffix}.png`)
}
