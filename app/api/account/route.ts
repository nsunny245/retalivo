import { NextResponse } from 'next/server';
import { verifiedSession } from '@/lib/supabase/server';
export async function GET() {
  const { client, user } = await verifiedSession();
  if (!user || !client) return NextResponse.json({ error: 'Sign in with a verified account.' }, { status: 401 });
  const { data, error } = await client.from('memberships').select('organization_id,role').eq('user_id', user.id);
  if (error) return NextResponse.json({ error: 'Unable to load memberships.' }, { status: 503 });
  return NextResponse.json({ memberships: data }, { headers: { 'Cache-Control': 'private, no-store' } });
}
