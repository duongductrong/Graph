import { Link } from '@tanstack/react-router'
import type { ReactNode } from 'react'

/** Building blocks for docs pages. Styling lives in `.docs-prose` (app.css). */

export function H2({ id, children }: { id: string; children: ReactNode }) {
  return (
    <h2 id={id}>
      <a href={`#${id}`} className="docs-anchor">
        {children}
      </a>
    </h2>
  )
}

export function Kbd({ children }: { children: ReactNode }) {
  return <kbd>{children}</kbd>
}

export function Callout({
  title,
  tone = 'note',
  children,
}: {
  title?: string
  tone?: 'note' | 'tip' | 'warning'
  children: ReactNode
}) {
  return (
    <aside className={`docs-callout docs-callout-${tone}`}>
      {title ? <p className="docs-callout-title">{title}</p> : null}
      <div>{children}</div>
    </aside>
  )
}

export function Steps({ children }: { children: ReactNode }) {
  return <ol className="docs-steps">{children}</ol>
}

export function Code({ children }: { children: string }) {
  return (
    <pre>
      <code>{children}</code>
    </pre>
  )
}

export type ShortcutRow = readonly [keys: string, action: string]

export function ShortcutTable({ rows }: { rows: readonly ShortcutRow[] }) {
  return (
    <div className="docs-table-wrap">
      <table>
        <thead>
          <tr>
            <th>Action</th>
            <th className="w-[1%] whitespace-nowrap">Shortcut</th>
          </tr>
        </thead>
        <tbody>
          {rows.map(([keys, action]) => (
            <tr key={`${keys}-${action}`}>
              <td>{action}</td>
              <td className="whitespace-nowrap">
                <kbd>{keys}</kbd>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  )
}

export function DefinitionTable({
  head,
  rows,
}: {
  head: readonly [string, string]
  rows: readonly (readonly [ReactNode, ReactNode])[]
}) {
  return (
    <div className="docs-table-wrap">
      <table>
        <thead>
          <tr>
            <th>{head[0]}</th>
            <th>{head[1]}</th>
          </tr>
        </thead>
        <tbody>
          {rows.map(([a, b], i) => (
            <tr key={i}>
              <td className="font-medium text-[var(--ink)]">{a}</td>
              <td>{b}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  )
}

export function Shot({ src, alt }: { src: string; alt: string }) {
  return (
    <figure className="docs-shot">
      <img src={src} alt={alt} loading="lazy" decoding="async" />
    </figure>
  )
}

export function DocLink({ slug, children }: { slug: string; children: ReactNode }) {
  return (
    <Link to="/docs/$slug" params={{ slug }}>
      {children}
    </Link>
  )
}
