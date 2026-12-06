import handler, { createServerEntry } from '@tanstack/react-start/server-entry'

export default createServerEntry({
  fetch(request) {
    const url = new URL(request.url)
    if (url.hostname === 'graph.atcharm.com') {
      const targetPath = url.pathname === '/' ? '/graph' : `/graph${url.pathname}`
      return Response.redirect(
        `https://atcharm.com${targetPath}${url.search}`,
        301,
      )
    }
    return handler.fetch(request)
  },
})
