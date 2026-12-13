import { useEffect, useRef } from 'react'
import { GraphAppIcon } from '~/components/Icons'

/**
 * One brand, two homes.
 *
 * The Graph lockup appears once: large in the hero while you read the intro,
 * then it "docks" into the header as the hero scrolls away (and flies back
 * when you return). Both lockups stay mounted so layout never shifts; only one
 * is visible at a time, and the hand-off is a FLIP animation: the incoming
 * lockup starts exactly where the outgoing one was and settles into place.
 *
 * Visibility is driven by `html[data-brand]` so the server render is already
 * correct: with a hero on the page the header slot starts hidden (`:has`),
 * without one the header slot is simply visible.
 */

type Slot = 'header' | 'hero'
type Part = 'icon' | 'name'

const parts: Record<Slot, Partial<Record<Part, HTMLElement>>> = {
  header: {},
  hero: {},
}

let docked: boolean | null = null

const EASING = 'cubic-bezier(0.22, 1, 0.36, 1)'
const DURATION = 560

function prefersReducedMotion() {
  return window.matchMedia('(prefers-reduced-motion: reduce)').matches
}

function setDocked(next: boolean, animate: boolean) {
  if (docked === next) return
  const from = next ? parts.hero : parts.header
  const to = next ? parts.header : parts.hero

  // First: where the outgoing lockup is right now.
  const firstRects = {
    icon: from.icon?.getBoundingClientRect(),
    name: from.name?.getBoundingClientRect(),
  }

  docked = next
  document.documentElement.dataset.brand = next ? 'docked' : 'hero'

  if (!animate || prefersReducedMotion()) return

  const heroRoot = parts.hero.icon?.closest<HTMLElement>('.brand-slot-hero')
  heroRoot?.classList.add('is-morphing')

  const animations: Animation[] = []
  for (const part of ['icon', 'name'] as const) {
    const el = to[part]
    const first = firstRects[part]
    if (!el || !first || first.width === 0) continue

    // Last: where the incoming lockup lives. Invert, then play.
    const last = el.getBoundingClientRect()
    const scale = first.width / last.width
    const dx = first.left - last.left
    const dy = first.top + first.height / 2 - (last.top + (last.height * scale) / 2)

    animations.push(
      el.animate(
        [
          { transform: `translate(${dx}px, ${dy}px) scale(${scale})` },
          { transform: 'translate(0, 0) scale(1)' },
        ],
        {
          duration: part === 'icon' ? DURATION : DURATION + 60,
          easing: EASING,
        },
      ),
    )
  }

  Promise.allSettled(animations.map((a) => a.finished)).then(() => {
    heroRoot?.classList.remove('is-morphing')
  })
}

function usePart(slot: Slot, part: Part) {
  const ref = useRef<HTMLSpanElement | null>(null)
  useEffect(() => {
    const el = ref.current
    if (!el) return
    parts[slot][part] = el
    return () => {
      if (parts[slot][part] === el) delete parts[slot][part]
    }
  }, [slot, part])
  return ref
}

/** Header lockup — the brand's resting place once you scroll. */
export function HeaderBrand() {
  const iconRef = usePart('header', 'icon')
  const nameRef = usePart('header', 'name')
  return (
    <span className="brand-slot-header inline-flex items-center gap-2.5">
      <span ref={iconRef} className="brand-part">
        <GraphAppIcon size={26} />
      </span>
      <span ref={nameRef} className="brand-part text-[17px] font-semibold tracking-[-0.02em]">
        Graph
      </span>
    </span>
  )
}

/** Hero lockup — owns the brand while the intro is on screen. */
export function HeroBrand() {
  const rootRef = useRef<HTMLDivElement | null>(null)
  const iconRef = usePart('hero', 'icon')
  const nameRef = usePart('hero', 'name')

  useEffect(() => {
    const root = rootRef.current
    if (!root) return

    // Dock once the lockup slides under the floating header bar.
    const HEADER_CLEARANCE = 84
    let first = true
    const observer = new IntersectionObserver(
      ([entry]) => {
        const above = entry.boundingClientRect.top < HEADER_CLEARANCE
        setDocked(!entry.isIntersecting && above, !first)
        first = false
      },
      { rootMargin: `-${HEADER_CLEARANCE}px 0px 0px 0px`, threshold: 0 },
    )
    observer.observe(root)

    return () => {
      observer.disconnect()
      docked = null
      delete document.documentElement.dataset.brand
    }
  }, [])

  return (
    <div ref={rootRef} className="brand-slot-hero flex items-center gap-2.5">
      <span ref={iconRef} className="brand-part">
        <GraphAppIcon size={40} />
      </span>
      <span
        ref={nameRef}
        className="brand-part text-[22px] font-semibold tracking-[-0.025em] text-[var(--ink)]"
      >
        Graph
      </span>
    </div>
  )
}
