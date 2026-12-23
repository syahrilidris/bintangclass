import { AuthShell } from '../auth-shell'
import { SignupForm } from './signup-form'
import { safeNext } from '@/lib/origin'

export const metadata = { title: 'Create account' }

export default async function SignupPage({ searchParams }: { searchParams: Promise<{ next?: string; email?: string }> }) {
  const { next, email } = await searchParams
  const to = safeNext(next)
  const bintang = to.startsWith('/connect')
  return (
    <AuthShell
      title={bintang ? 'Create your Bintang account' : 'Create your account'}
      lead={bintang ? 'It’s free, and it works in every Bintang app.' : 'Free for up to 10 students. Set up your centre in a couple of minutes.'}
      bintang={bintang}
    >
      <SignupForm next={to} email={email} />
    </AuthShell>
  )
}
