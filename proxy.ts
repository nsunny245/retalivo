import { createServerClient } from '@supabase/ssr';
import { NextResponse, type NextRequest } from 'next/server';
import { supabaseConfig, sessionCookieOptions } from './lib/supabase/config';
import {securityHeaders} from './lib/security';
import {requestLimit} from './lib/rate-limit';
export async function proxy(request: NextRequest) {
  const nonce = Buffer.from(crypto.randomUUID()).toString('base64');
  const headers = securityHeaders(nonce, process.env.NODE_ENV === 'production', process.env.NEXT_PUBLIC_SUPABASE_URL);
  const apply = (response: NextResponse) => {
    Object.entries(headers).forEach(([name,value]) => response.headers.set(name,value));
    response.headers.set('Cache-Control', 'private, no-store');
    return response;
  };
  if (request.nextUrl.pathname.startsWith('/api/')) {
    if (['POST','PUT','PATCH','DELETE'].includes(request.method) && request.headers.get('origin') !== new URL(process.env.NEXT_PUBLIC_SITE_URL || request.url).origin) return apply(NextResponse.json({error:'Invalid request origin.'},{status:403}));
    const limited = await requestLimit(request); if (limited) return apply(limited);
  }
  request.headers.set('x-nonce', nonce);
  request.headers.set('Content-Security-Policy', headers['Content-Security-Policy']);
  let response = NextResponse.next({request:{headers:request.headers}});
  const config = supabaseConfig();
  const path = request.nextUrl.pathname;
  // API handlers verify/refresh their own session in writable Route Handlers.
  // Proxy still refreshes cookies for Server Components, where they are read-only.
  if (config && (path.startsWith('/app') || path.startsWith('/founder') || path.startsWith('/auth/') || path === '/update-password')) {
    const client = createServerClient(config.url, config.key, { cookieOptions:sessionCookieOptions, cookies: {
      getAll: () => request.cookies.getAll(),
      setAll(values) {
        values.forEach(({ name, value }) => request.cookies.set(name, value));
        response = NextResponse.next({request:{headers:request.headers}});
        values.forEach(({ name, value, options }) => response.cookies.set(name, value, options));
      },
    }});
    await client.auth.getUser();
  }
  return apply(response);
}
export const config = {matcher:['/((?!_next/static|_next/image|favicon.ico|.*\\.(?:png|jpg|jpeg|svg|webp|ico|woff2)$).*)']};
