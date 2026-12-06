import { createFileRoute, Link, redirect } from '@tanstack/react-router'
import { Footer, TopNav } from '~/components/Chrome'
import { BottomCta } from '~/components/ShowcaseBottom'
import { withBase } from '~/lib/base'
import { getReleaseMeta } from '~/lib/release'

export const Route = createFileRoute('/architecture')({
  beforeLoad: () => {
    throw redirect({ to: '/' })
  },
  loader: () => getReleaseMeta(),
  head: () => ({
    meta: [
      { title: 'Architecture — Graph for macOS' },
      {
        name: 'description',
        content:
          'How Graph achieves 120 Hz scrolling, strict layer isolation, Liquid Glass surfaces, and zero-sandbox Git execution on macOS.',
      },
    ],
  }),
  component: ArchitecturePage,
})

const LAYERS = [
  {
    name: 'App/',
    mayUse: 'Everything',
    rule: 'Declares macOS scenes (Workspace, Diff, Compare, Settings), menu commands, menu bar companion, graph:// deep links, notifications, and background AutoFetchScheduler; holds zero feature logic.',
  },
  {
    name: 'Features/',
    mayUse: 'Components, DesignSystem, Core, RepositoryStore',
    rule: 'Organized by what the user sees (History, Changes, Diff, Compare, Merge, Rebase, Reflog, QuickCommit, Sidebar, Settings). Isolated per screen.',
  },
  {
    name: 'Components/',
    mayUse: 'DesignSystem, Core/Models',
    rule: 'Promoted only when 2+ features share a view: AvatarView, FileStatusBadge, CanvasText, RowControls.',
  },
  {
    name: 'DesignSystem/',
    mayUse: 'SwiftUI, Core/Models',
    rule: 'Tokens for Palette, AppFont, CodeFont, Radius, Spacing, and Surface glass helpers. No raw sizes or hexes in views.',
  },
  {
    name: 'Core/',
    mayUse: 'Foundation only',
    rule: 'Zero UI imports. Pure value types and parsers (DiffParser, ConflictParser, GraphLayout, HunkPatch, Blame, HistorySearch, Reflog, SubmoduleDiffInfo, InteractiveRebasePlan, AIProvider, RepositoryWatcher).',
  },
  {
    name: 'GraphCLI/ & AskpassHelper/',
    mayUse: 'Foundation only',
    rule: 'Bundled helper executables: graph CLI (graph quick, graph commit, graph open) and graph-askpass for inline SSH & HTTPS authentication.',
  },
]

const PRINCIPLES = [
  {
    title: 'One continuous sheet',
    body: 'Content has no opaque editor plate. Panes, headers, and the commit graph sit directly on the wallpaper-tinted window background.',
  },
  {
    title: 'Glass is for things that float or act',
    body: 'Toasts, inline cards, capsules, and controls use glassEffect on macOS 26 with .regularMaterial fallbacks on macOS 14–15. Lists and code never do.',
  },
  {
    title: 'Colour means something in Git',
    body: 'Lanes identify branches; green, red, blue, and yellow mean added, deleted, modified, and conflicted. Nothing else is arbitrarily coloured.',
  },
  {
    title: 'CoreGraphics where scrolling hurts',
    body: 'Commit history, changed files, wrapped diffs, and paged reflogs run on NSTableView with recycled CoreGraphics cells and O(1) row height math—staying under 8.3 ms at 120 Hz.',
  },
]

function ArchitecturePage() {
  const meta = Route.useLoaderData()

  return (
    <>
      <TopNav meta={meta} alwaysVisible />
      <main className="bento-page pt-[76px]">
        {/* Header Bento */}
        <section className="bento-card bento-inset space-y-6">
          <div className="flex items-center gap-3 font-mono text-[12px] text-[var(--ink-faint)]">
            <Link to="/" className="hover:text-[var(--ink)] no-underline">
              Graph
            </Link>
            <span>/</span>
            <span className="text-[var(--ink-body)]">Architecture</span>
          </div>

          <h1 className="m-0 text-[clamp(32px,3.2vw,48px)] font-normal leading-[1.08] tracking-[-0.036em] max-w-[760px]">
            <span className="text-[var(--ink)]">Engineered for native speed.</span>{' '}
            <span className="text-[var(--ink-2)]">
              Clean layers, Foundation-only core, and 120 Hz scrolling.
            </span>
          </h1>

          <p className="m-0 max-w-[680px] text-[16px] leading-[1.55] text-[var(--ink-body)]">
            Graph is built in SwiftUI and AppKit for {meta.minMacOS}, driving
            your system <code>git</code> CLI through <code>Process</code> with
            no sandbox—so SSH keys, credential helpers, and hooks behave
            identically to your terminal.
          </p>
        </section>

        {/* Principles 2x2 Bento */}
        <section className="grid grid-cols-1 md:grid-cols-2 gap-[var(--pane-gap)]">
          {PRINCIPLES.map((p) => (
            <article key={p.title} className="bento-card bento-inset">
              <div className="run-in">
                <h2>{p.title}.</h2> <p>{p.body}</p>
              </div>
            </article>
          ))}
        </section>

        {/* Living Design System Screenshot Bento */}
        <section className="bento-card bento-card-dark dark-surface grid grid-cols-1 lg:grid-cols-[minmax(0,0.85fr)_minmax(0,1.15fr)] items-center">
          <div className="bento-inset space-y-5">
            <div className="run-in">
              <h2>A living Design System catalogue.</h2>{' '}
              <p>
                Every font size, spacing token, adaptive Git tint, and Liquid
                Glass surface is audited inside a real Debug window (
                <code>⌥⌘D</code>) so offscreen approximations never hide real
                glass behaviour.
              </p>
            </div>
          </div>
          <div className="p-6 sm:p-10 flex items-center justify-center">
            <img
              src={withBase('/screenshots/design-system.png')}
              alt="Graph living Design System window showing typography scale and adaptive Git change colors"
              className="real-shot max-w-[580px]"
            />
          </div>
        </section>

        {/* Layer Rules Table Card */}
        <section className="bento-card bento-inset space-y-8">
          <div className="run-in max-w-[680px]">
            <h2>Strict dependency layers.</h2>{' '}
            <p>
              <code>Core/</code> imports only Foundation so Git parsing, LCS
              word diffs, graph lane assignment, and conflict resolution run in
              milliseconds under unit tests without a host app.
            </p>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse text-[14px]">
              <thead>
                <tr className="border-b border-[var(--rule)] font-mono text-[12px] text-[var(--ink-faint)]">
                  <th className="py-3 pr-6 font-normal">Layer</th>
                  <th className="py-3 pr-6 font-normal">May use</th>
                  <th className="py-3 font-normal">Boundary</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-white/[0.06]">
                {LAYERS.map((layer) => (
                  <tr key={layer.name}>
                    <td className="py-4 pr-6 font-mono text-[var(--ink)] whitespace-nowrap">
                      {layer.name}
                    </td>
                    <td className="py-4 pr-6 text-[var(--ink-body)] whitespace-nowrap">
                      {layer.mayUse}
                    </td>
                    <td className="py-4 text-[var(--ink-muted)] leading-relaxed">
                      {layer.rule}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>

        <BottomCta meta={meta} />
      </main>
      <Footer meta={meta} />
    </>
  )
}
