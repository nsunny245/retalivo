'use client';
import { createBrowserClient } from '@supabase/ssr';
import { supabaseConfig, sessionCookieOptions } from './config';
export function browserClient() {
  const config = supabaseConfig();
  if (!config) throw Error('Account access is not configured on this installation. The demo is still available.');
  return createBrowserClient(config.url, config.key, {cookieOptions:sessionCookieOptions});
}
