import {createClient} from '@supabase/supabase-js';
import {faultScope} from './operations';
export async function reportFault(source: string) {
  const scope=faultScope(source);
  // Allowlisted metadata only. Never include errors, paths, bodies, cookies or headers.
  console.error(JSON.stringify({event:'retalivo_runtime_fault',scope,at:new Date().toISOString()}));
  const url=process.env.NEXT_PUBLIC_SUPABASE_URL,key=process.env.SUPABASE_SECRET_KEY||process.env.SUPABASE_SERVICE_ROLE_KEY;
  if(!url||!key)return;
  try {
    const c=createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false},global:{fetch:(input,init)=>fetch(input,{...init,signal:AbortSignal.timeout(2000)})}});
    await c.rpc('record_runtime_fault',{source_scope:scope});
  } catch { /* The independent HTTP monitor detects provider outages. Never recurse or log credentials. */ }
}
