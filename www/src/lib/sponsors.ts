export interface Sponsor {
  id: string
  name: string
  logo: string
  darkLogo?: string
  href: string
  description?: string
}

export const OPEN_SOURCE = {
  repoUrl: 'https://github.com/duongductrong/Graph',
  licenseUrl: 'https://github.com/duongductrong/Graph/blob/master/LICENSE',
  issuesUrl: 'https://github.com/duongductrong/Graph/issues',
  license: 'BSD 3-Clause',
} as const

export const SPONSOR_LINKS = {
  github: 'https://github.com/sponsors/duongductrong',
  kofi: 'https://ko-fi.com/duongductrong',
  paypal: 'https://www.paypal.me/duongductrong',
} as const

/** Add active sponsors here; empty renders the compact "Become a sponsor" prompt. */
export const SPONSORS: Sponsor[] = []
