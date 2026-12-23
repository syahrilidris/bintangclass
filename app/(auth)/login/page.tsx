import { AuthShell } from '../auth-shell'
import { LoginForm } from './login-form'
import { safeNext } from '@/lib/origin'

export const metadata = { title: 'Sign in' }

export default async function LoginPage({ searchParams }: { searchParams: Promise<{ next?: string; error?: string }> }) {
  const { next, error } = await searchParams
  const to = safeNext(next)
  const bintang = to.startsWith('/connect')
  return (
    <AuthShell
      title={bintang ? 'Sign in with Bintang' : 'Sign in'}
      lead={bintang ? 'Use the same email and password in every Bintang app.' : 'Welcome back. Your centres are where you left them.'}
      bintang={bintang}
    >
      {error ? <p className="notice notice-error mb-4">That link has expired or was already used. Sign in again.</p> : null}
      <LoginForm next={to} />
      {to.startsWith('/connect?') ? (
        <p className="notice notice-info mt-4">Used Google in the kids app before? Go back and choose Google, or create a Bintang account with the same email. Your family stays the same either way.</p>
      ) : null}
    </AuthShell>
  )
}
