import { NextResponse } from 'next/server';
import { serverClient } from '@/lib/supabase/server';
import { sameOrigin } from '@/lib/access';
export async function POST(request: Request) {
  if (!sameOrigin(request.headers.get('origin'), request.url)) return new Response('Invalid request origin.', { status: 403 });
  const client = await serverClient();
  if (client) {
    const { error } = await client.auth.signOut({ scope: 'local' });
    if (error) return new Response('Unable to sign out. Please try again.', { status: 503 });
  }
  return NextResponse.redirect(new URL('/sign-in', request.url), 303);
}
