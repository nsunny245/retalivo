import { createServerClient } from '@supabase/ssr';
import { cookies } from 'next/headers';
import { supabaseConfig, sessionCookieOptions } from './config';
export async function serverClient() {
  const config = supabaseConfig();
  if (!config) return null;
  const store = await cookies();
  return createServerClient(config.url, config.key, {
    cookieOptions:sessionCookieOptions,
    cookies: {
      getAll: () => store.getAll(),
      setAll(values) {
        try { values.forEach(({ name, value, options }) => store.set(name, value, options)); }
        catch { /* Server Components are read-only; Proxy refreshes cookies. */ }
      },
    },
  });
}
export async function verifiedSession() {
  const client = await serverClient();
  if (!client) return { client: null, user: null };
  const { data: { user }, error } = await client.auth.getUser();
  return { client, user: !error && user?.email_confirmed_at ? user : null };
}
