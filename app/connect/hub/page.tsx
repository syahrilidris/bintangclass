import { redirect } from 'next/navigation'
import { AuthShell } from '../../(auth)/auth-shell'
import { createClient } from '@/lib/supabase/server'
import { HUB_ORIGIN } from '@/lib/origin'
import { Go } from './go'

export const metadata = { title: 'Parent HQ', robots: { index: false } }

// Parent HQ's "Sign in" button. Parent HQ reads the account through /api/hq, so this page only has to
// make sure the person is signed in and send them back.
export default async function HubPage() {
  const supabase = await createClient()
  const { data } = await supabase.auth.getUser()
  if (!data.user) redirect(`/login?next=${encodeURIComponent('/connect/hub')}`)
  const href = `${HUB_ORIGIN}/#overview`
  return (
    <AuthShell title="You’re signed in" lead="Taking you back to Parent HQ." bintang>
      <Go href={href} />
    </AuthShell>
  )
}
