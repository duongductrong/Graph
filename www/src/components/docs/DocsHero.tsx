export function DocsHero({
  eyebrow,
  title,
  description,
  updated,
}: {
  eyebrow: string
  title: string
  description: string
  updated?: string
}) {
  return (
    <header className="mb-10 pb-8 border-b border-[var(--rule)]">
      <span className="eyebrow">{eyebrow}</span>
      <h1 className="mt-3 mb-0 text-[32px] md:text-[40px] font-semibold tracking-[-0.035em] leading-[1.1] text-[var(--ink)]">
        {title}
      </h1>
      <p className="mt-3 mb-0 max-w-2xl text-[16px] md:text-[18px] leading-relaxed text-[var(--ink-muted)]">
        {description}
      </p>
      {updated && (
        <p className="mt-4 mb-0 text-[12px] text-[var(--ink-faint)]">Last updated {updated}</p>
      )}
    </header>
  )
}
