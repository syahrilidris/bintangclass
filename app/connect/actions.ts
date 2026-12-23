'use server'

import { redirect } from 'next/navigation'
import { createClient } from '@/lib/supabase/server'

const fields = (form: FormData) => ({
  redirect_uri: String(form.get('redirect_uri') ?? ''),
  state: String(form.get('state') ?? ''),
  code_challenge: String(form.get('code_challenge') ?? ''),
})

/** Make a one-time code and take the person back to the app. The database only accepts our own apps' addresses. */
export async function continueToApp(form: FormData) {
  const f = fields(form)
  const supabase = await createClient()
  const { data: code, error } = await supabase.rpc('connect_new_code', { p_redirect: f.redirect_uri, p_challenge: f.code_challenge })
  if (error || !code) redirect(`/connect?${new URLSearchParams(f)}`)
  const url = new URL(f.redirect_uri)
  url.searchParams.set('code', code)
  url.searchParams.set('state', f.state)
  redirect(url.href)
}

/** Sign out on this device only, then sign in as someone else and come back here. */
export async function switchAccount(form: FormData) {
  const supabase = await createClient()
  await supabase.auth.signOut({ scope: 'local' })
  redirect(`/login?next=${encodeURIComponent(`/connect?${new URLSearchParams(fields(form))}`)}`)
}
