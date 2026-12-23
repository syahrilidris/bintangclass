import { NextResponse, type NextRequest } from 'next/server'
import { createClient } from '@/lib/supabase/server'
import { HUB_ORIGIN } from '@/lib/origin'

export async function POST(request: NextRequest) {
  // Signing out from Parent HQ goes back there.
  const toHub = (await request.formData().catch(() => null))?.get('to') === 'hub'
  const supabase = await createClient()
  await supabase.auth.signOut()
  return NextResponse.redirect(toHub ? `${HUB_ORIGIN}/` : new URL('/', request.nextUrl.origin), { status: 303 })
}
