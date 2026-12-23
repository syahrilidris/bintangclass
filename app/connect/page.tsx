import { redirect } from 'next/navigation'
import { AuthShell } from '../(auth)/auth-shell'
import { Submit } from '@/components/submit'
import { createClient } from '@/lib/supabase/server'
import { continueToApp, switchAccount } from './actions'

export const metadata = { title: 'Continue with Bintang', robots: { index: false }, referrer: 'no-referrer' as const }

type Params = { redirect_uri?: string; state?: string; code_challenge?: string }

// "Continue with Bintang": another Bintang app sent this person here to sign in with their account.
export default async function ConnectPage({ searchParams }: { searchParams: Promise<Params> }) {
  const { redirect_uri = '', state = '', code_challenge = '' } = await searchParams
  const supabase = await createClient()
  const { data: app } = await supabase.rpc('connect_app', { p_redirect: String(redirect_uri) })
  if (!app || !/^[A-Za-z0-9_-]{43}$/.test(String(code_challenge)) || !state) {
    return (
      <AuthShell title="This link isn’t complete" lead="Go back to the app you came from and choose “Continue with Bintang” again." bintang>
        {null}
      </AuthShell>
    )
  }

  const here = `/connect?${new URLSearchParams({ redirect_uri, state, code_challenge })}`
  const { data } = await supabase.auth.getUser()
  if (!data.user) redirect(`/login?next=${encodeURIComponent(here)}`)

  return (
    <AuthShell title={`Continue to ${app}`} lead="You’re signed in to your Bintang account." bintang>
      <p className="panel break-all px-4 py-3 font-semibold">{data.user.email}</p>
      <form action={continueToApp} className="mt-4 grid gap-3">
        <input type="hidden" name="redirect_uri" value={redirect_uri} />
        <input type="hidden" name="state" value={state} />
        <input type="hidden" name="code_challenge" value={code_challenge} />
        <Submit pending="Opening…">Continue</Submit>
        <button formAction={switchAccount} className="btn btn-quiet">Use a different account</button>
      </form>
      <p className="mt-4 text-sm text-muted">{app} will see your name and email address, nothing from your classes.</p>
    </AuthShell>
  )
}
