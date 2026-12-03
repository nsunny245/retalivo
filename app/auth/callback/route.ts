import { NextResponse } from 'next/server';
import { serverClient } from '@/lib/supabase/server';
import { callbackDestination } from '@/lib/access';
export async function GET(request: Request) {
  const url = new URL(request.url);
  const client = await serverClient();
  const code = url.searchParams.get('code');
  if (client && code) {
    const { error } = await client.auth.exchangeCodeForSession(code);
    if (!error) return NextResponse.redirect(new URL(callbackDestination(url.searchParams.get('next')), url.origin), { headers: { 'Cache-Control': 'no-store' } });
  }
  return NextResponse.redirect(new URL('/sign-in?notice=link-expired', url.origin));
}
