import { createFileRoute } from '@tanstack/react-router'
import { Footer, TopNav } from '~/components/Chrome'
import { HeroSection } from '~/components/HeroSection'
import { OpenSourceSection } from '~/components/OpenSourceSection'
import {
  BottomCta,
  CapabilitiesGrid,
  IntegrationsCard,
  PlatformCraftPair,
  StagingHistoryPair,
} from '~/components/ShowcaseBottom'
import {
  IntroCard,
  SwitcherStoryRow,
  WorkflowCard,
} from '~/components/ShowcaseTop'
import { getReleaseMeta } from '~/lib/release'

export const Route = createFileRoute('/')({
  loader: () => getReleaseMeta(),
  component: HomePage,
})

function HomePage() {
  const meta = Route.useLoaderData()

  return (
    <>
      <TopNav meta={meta} />
      <main className="bento-page">
        <HeroSection meta={meta} />
        <IntroCard />
        <SwitcherStoryRow />
        <WorkflowCard />
        <PlatformCraftPair />
        <StagingHistoryPair />
        <IntegrationsCard />
        <CapabilitiesGrid />
        <OpenSourceSection meta={meta} />
        <BottomCta meta={meta} />
      </main>
      <Footer meta={meta} />
    </>
  )
}
