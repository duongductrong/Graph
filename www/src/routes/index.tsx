import { createFileRoute } from '@tanstack/react-router'
import { Footer, TopNav } from '~/components/Chrome'
import { HeroSection, ShowcaseCarousel } from '~/components/HeroSection'
import { FaqSection, OpenSourceSection } from '~/components/OpenSourceSection'
import {
  BottomCta,
  CraftPair,
  IntegrationsSection,
  StagingComparePair,
} from '~/components/ShowcaseBottom'
import { FeaturesGrid, SwitcherStory, WorkflowSection } from '~/components/ShowcaseTop'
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
      <main className="page-container pb-20 sm:pb-24 md:pb-32">
        <HeroSection meta={meta} />
        <ShowcaseCarousel />

        <div className="mt-24 sm:mt-28 md:mt-36 flex flex-col gap-24 sm:gap-28 md:gap-36">
          <FeaturesGrid />
          <WorkflowSection />
          <div className="flex flex-col gap-4">
            <SwitcherStory />
            <StagingComparePair />
            <CraftPair />
          </div>
          <IntegrationsSection />
          <OpenSourceSection meta={meta} />
          <FaqSection meta={meta} />
          <BottomCta meta={meta} />
        </div>
      </main>
      <Footer meta={meta} />
    </>
  )
}
