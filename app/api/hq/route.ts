import { createClient } from '@/lib/supabase/server'
import { HUB_ORIGIN } from '@/lib/origin'

// Parent HQ (hub.bintangkids.com) saves its family profiles here, as the person signed in to Bintang.
// Both sites are under bintangkids.com, so the browser sends the session cookie along. Only Parent HQ's
// exact address may call this, and Row Level Security limits each person to their own row.
export const runtime = 'nodejs'

const MAX = 24_000

const headers = {
  'access-control-allow-origin': HUB_ORIGIN,
  'access-control-allow-credentials': 'true',
  'access-control-allow-methods': 'GET, PUT, OPTIONS',
  'access-control-allow-headers': 'content-type',
  'access-control-max-age': '86400',
  vary: 'origin',
  'cache-control': 'no-store',
}
const reply = (body: unknown, status = 200) => Response.json(body, { status, headers })
const fromHub = (req: Request) => req.headers.get('origin') === HUB_ORIGIN

export function OPTIONS() {
  return new Response(null, { status: 204, headers })
}

/** Who is signed in, and what they saved. */
export async function GET(req: Request) {
  if (!fromHub(req)) return reply({ error: 'Not allowed.' }, 403)
  const supabase = await createClient()
  const { data } = await supabase.auth.getUser()
  if (!data.user) return reply({ signedIn: false })
  const { data: row, error } = await supabase.from('parent_hq').select('doc').eq('user_id', data.user.id).maybeSingle()
  if (error) return reply({ error: 'Could not load your profiles.' }, 500)
  return reply({ signedIn: true, email: data.user.email, doc: row?.doc ?? null })
}

/** Save the family's profiles. */
export async function PUT(req: Request) {
  if (!fromHub(req)) return reply({ error: 'Not allowed.' }, 403)
  const supabase = await createClient()
  const { data } = await supabase.auth.getUser()
  if (!data.user) return reply({ error: 'Please sign in.' }, 401)
  const text = await req.text()
  if (text.length > MAX) return reply({ error: 'Too much to save.' }, 413)
  let doc: unknown
  try {
    doc = JSON.parse(text).doc
  } catch {
    doc = null
  }
  if (!doc || typeof doc !== 'object' || Array.isArray(doc)) return reply({ error: 'Invalid data.' }, 400)
  const { error } = await supabase.from('parent_hq').upsert({ user_id: data.user.id, doc: doc as never, updated_at: new Date().toISOString() })
  if (error) return reply({ error: 'Could not save.' }, 500)
  return reply({ ok: true })
}
