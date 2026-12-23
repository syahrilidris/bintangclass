import { redirect } from 'next/navigation'
import { AuthShell } from '../../(auth)/auth-shell'
import { SignOutButton } from '@/components/offline'
import { createClient } from '@/lib/supabase/server'
import { HUB_ORIGIN } from '@/lib/origin'

export const metadata = { title: 'Sign out', robots: { index: false } }

// Parent HQ's "Sign out" button. Signing out happens here because this is where the account and any
// pages saved for offline use live.
export default async function SignOutPage() {
  const supabase = await createClient()
  const { data } = await supabase.auth.getUser()
  if (!data.user) redirect(`${HUB_ORIGIN}/`)
  return (
    <AuthShell title="Sign out of Bintang?" lead="This signs you out of Parent HQ and Bintang Class. The kids app stays signed in until you sign out there." bintang>
      <p className="panel mb-4 break-all px-4 py-3 font-semibold">{data.user.email}</p>
      <div className="flex flex-wrap items-center gap-3">
        <SignOutButton to="hub" className="btn btn-primary" />
        <a href={`${HUB_ORIGIN}/#overview`} className="btn btn-quiet">Stay signed in</a>
      </div>
    </AuthShell>
  )
}
