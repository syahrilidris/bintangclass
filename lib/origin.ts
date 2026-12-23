import { headers } from 'next/headers'

export { safeNext } from './safe-next'

/** Parent HQ's address (another origin only in local tests). */
export const HUB_ORIGIN = process.env.HUB_ORIGIN ?? 'https://hub.bintangkids.com'

/** The site's own origin, for links in emails and invite links. */
export async function getOrigin(): Promise<string> {
  const h = await headers()
  const host = h.get('x-forwarded-host') ?? h.get('host') ?? 'localhost:3000'
  const proto = h.get('x-forwarded-proto') ?? (host.startsWith('localhost') ? 'http' : 'https')
  return `${proto}://${host}`
}
