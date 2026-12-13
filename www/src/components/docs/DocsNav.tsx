import { useEffect, useRef } from 'react'
import { Link, useRouterState } from '@tanstack/react-router'
import { DOCS, DOCS_GROUPS, type DocPage } from '~/lib/docs'

interface NavItem {
  slug: string | null
  label: string
}

function useNavGroups() {
  return DOCS_GROUPS.map((group) => ({
    label: group,
    items: [
      ...(group === 'Getting started' ? [{ slug: null, label: 'Overview' }] : []),
      ...DOCS.filter((d) => d.group === group).map((d) => ({ slug: d.slug, label: d.title })),
    ] as NavItem[],
  }))
}

function NavLink({ item, className }: { item: NavItem; className: string }) {
  if (item.slug === null) {
    return (
      <Link
        to="/docs"
        className={className}
        activeOptions={{ exact: true }}
        activeProps={{ className: `${className} is-active`, 'aria-current': 'page' }}
      >
        {item.label}
      </Link>
    )
  }
  return (
    <Link
      to="/docs/$slug"
      params={{ slug: item.slug }}
      className={className}
      activeProps={{ className: `${className} is-active`, 'aria-current': 'page' }}
    >
      {item.label}
    </Link>
  )
}

export function DocsSidebar() {
  const groups = useNavGroups()
  const pathname = useRouterState({ select: (st) => st.location.pathname })
  const pillsRef = useRef<HTMLElement>(null)

  // Keep the current page's pill visible in the mobile row.
  useEffect(() => {
    const row = pillsRef.current
    const active = row?.querySelector<HTMLElement>('.is-active')
    if (!row || !active) return
    row.scrollTo({ left: active.offsetLeft - row.clientWidth / 2 + active.clientWidth / 2 })
  }, [pathname])

  return (
    <>
      {/* Mobile: one horizontally scrolling row */}
      <div className="lg:hidden pt-24 sm:pt-28 pb-4 mb-2 border-b border-[var(--rule)]">
        <p className="m-0 mb-2 text-[12px] font-medium text-[var(--ink-faint)]">Documentation</p>
        <nav
          ref={pillsRef}
          aria-label="Documentation"
          className="no-scrollbar -mx-5 sm:-mx-8 flex gap-1 overflow-x-auto px-5 sm:px-8"
        >
          {groups.flatMap((g) => g.items).map((item) => (
            <NavLink key={item.slug ?? 'overview'} item={item} className="docs-nav-pill" />
          ))}
        </nav>
      </div>

      {/* Desktop: sticky grouped list */}
      <aside
        aria-label="Documentation sidebar"
        className="hidden lg:flex lg:flex-col w-56 shrink-0 sticky top-24 self-start pt-12 max-h-[calc(100vh-6rem)] overflow-y-auto pb-10 no-scrollbar"
      >
        <nav className="flex flex-col gap-7">
          {groups.map((group) => (
            <div key={group.label} className="flex flex-col gap-2">
              <p className="m-0 text-[12px] font-medium text-[var(--ink-faint)]">{group.label}</p>
              <ul className="m-0 p-0 list-none flex flex-col gap-0.5">
                {group.items.map((item) => (
                  <li key={item.slug ?? 'overview'}>
                    <NavLink item={item} className="docs-nav-link" />
                  </li>
                ))}
              </ul>
            </div>
          ))}
        </nav>
      </aside>
    </>
  )
}

export function DocsPager({ current }: { current: DocPage }) {
  const order = [null, ...DOCS] as const
  const i = order.findIndex((d) => d?.slug === current.slug)
  const prev = order[i - 1]
  const next = order[i + 1]

  return (
    <nav aria-label="Pager" className="mt-16 pt-8 border-t border-[var(--rule)] grid grid-cols-1 sm:grid-cols-2 gap-3">
      <div>
        {prev !== undefined && (
          <PagerCard label="Previous" doc={prev} />
        )}
      </div>
      <div>{next && <PagerCard label="Next" doc={next} align="end" />}</div>
    </nav>
  )
}

function PagerCard({
  label,
  doc,
  align = 'start',
}: {
  label: string
  doc: DocPage | null
  align?: 'start' | 'end'
}) {
  const cls = `docs-pager-card ${align === 'end' ? 'items-end text-right' : ''}`
  const inner = (
    <>
      <span className="text-[12px] text-[var(--ink-faint)]">
        {align === 'end' ? `${label} →` : `← ${label}`}
      </span>
      <span className="text-[15px] font-medium text-[var(--ink)]">{doc ? doc.title : 'Overview'}</span>
    </>
  )
  return doc ? (
    <Link to="/docs/$slug" params={{ slug: doc.slug }} className={cls}>
      {inner}
    </Link>
  ) : (
    <Link to="/docs" className={cls}>
      {inner}
    </Link>
  )
}
