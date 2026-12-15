import {createClient} from '@supabase/supabase-js';
import {createHmac} from 'node:crypto';
import {NextResponse} from 'next/server';
// This client can only call a fixed-policy RPC here. Never expose it to tenant handlers.
export async function requestLimit(request: Request) {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const secret = process.env.SUPABASE_SECRET_KEY || process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (process.env.NODE_ENV !== 'production' && !process.env.VERCEL) return null;
  if (!url || !secret) return unavailable();
  // Vercel overwrites X-Forwarded-For. Other hosting must provide a trusted adapter.
  const ip = process.env.VERCEL ? request.headers.get('x-forwarded-for')?.split(',')[0]?.trim() : null;
  if (!ip) return unavailable();
  const path = new URL(request.url).pathname;
  const scope = path === '/api/leads' ? 'lead' : path === '/api/kiosk' ? 'kiosk' : 'api';
  const key = createHmac('sha256', secret).update(ip).digest('hex');
  try {
    const client = createClient(url, secret, {auth:{persistSession:false,autoRefreshToken:false}});
    const {data,error} = await client.rpc('consume_request_limit', {subject_hash:key, scope});
    if (error || !data || typeof data.allowed !== 'boolean') return unavailable();
    if (!data.allowed) return NextResponse.json({error:'Too many requests. Please wait and retry the same action.'}, {status:429,headers:{'Retry-After':String(data.retryAfter),'Cache-Control':'private, no-store'}});
    return null;
  } catch { return unavailable(); }
}
function unavailable() { return NextResponse.json({error:'Request protection is temporarily unavailable. Please try again.'},{status:503,headers:{'Cache-Control':'private, no-store','Retry-After':'10'}}); }
