import { createServerClient } from '@supabase/ssr';
import { NextResponse, type NextRequest } from 'next/server';
import { supabaseConfig } from './lib/supabase/config';
export async function proxy(request: NextRequest) {
  const config = supabaseConfig();
  if (!config) return NextResponse.next();
  let response = NextResponse.next({ request });
  const client = createServerClient(config.url, config.key, { cookies: {
    getAll: () => request.cookies.getAll(),
    setAll(values) {
      values.forEach(({ name, value }) => request.cookies.set(name, value));
      response = NextResponse.next({ request });
      values.forEach(({ name, value, options }) => response.cookies.set(name, value, options));
    },
  }});
  await client.auth.getUser();
  response.headers.set('Cache-Control', 'private, no-store');
  return response;
}
export const config = { matcher: ['/app/:path*', '/founder/:path*', '/api/platform', '/api/onboarding', '/api/branches', '/api/account', '/api/invitations', '/api/employees', '/api/attendance', '/api/shifts', '/api/attendance-requests', '/api/attendance-reports', '/api/catalog', '/api/stock', '/api/receiving', '/api/transfers', '/api/inventory', '/api/checkout', '/api/pos-actions', '/api/finance', '/api/dashboard', '/api/exports', '/update-password'] };
