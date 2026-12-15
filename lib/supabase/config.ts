export function supabaseConfig() {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY || process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  return url && key ? { url, key } : null;
}

// Supabase SSR needs browser-readable tokens for refresh; HttpOnly is incompatible.
export const sessionCookieOptions = {path:'/',sameSite:'lax' as const,secure:process.env.NODE_ENV === 'production'};
