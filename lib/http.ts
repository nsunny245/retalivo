import { NextResponse } from 'next/server';
import { sameOrigin } from './access';
import { verifiedSession } from './supabase/server';
export async function authenticatedRequest(request: Request) {
  if (!sameOrigin(request.headers.get('origin'), process.env.NEXT_PUBLIC_SITE_URL || request.url)) return { error: NextResponse.json({ error: 'Invalid request origin.' }, { status: 403 }), client: null, user: null };
  const { client, user } = await verifiedSession();
  if (!client) return { error: NextResponse.json({ error: 'Account access is not configured.' }, { status: 503 }), client: null, user: null };
  if (!user) return { error: NextResponse.json({ error: 'Sign in with a verified account.' }, { status: 401 }), client: null, user: null };
  return { client, user, error: null };
}
export async function smallJson(request: Request) {
  if (Number(request.headers.get('content-length') || 0) > 4096) throw Error('Request too large.');
  const text = await request.text();
  if (text.length > 4096) throw Error('Request too large.');
  return JSON.parse(text);
}
export function databaseError(error: { code?: string; message: string }) {
  const expected = ['42501', '22023', '23505', '23514'].includes(error.code || '');
  return NextResponse.json({ error: expected ? error.message : 'The request could not be completed. Please try again.' }, { status: error.code === '42501' ? 403 : expected ? 400 : 503 });
}
