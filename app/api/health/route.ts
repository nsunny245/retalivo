import {createClient} from '@supabase/supabase-js';
import {supabaseConfig} from '@/lib/supabase/config';
import {healthResult} from '@/lib/operations';
export const dynamic='force-dynamic';
export async function GET(){
 let ready=false;const config=supabaseConfig();
 if(config)try{
  const c=createClient(config.url,config.key,{auth:{persistSession:false,autoRefreshToken:false},global:{fetch:(input,init)=>fetch(input,{...init,signal:AbortSignal.timeout(4000)})}});
  const r=await c.rpc('operations_probe');ready=!r.error&&r.data===true;
 }catch{/* Return fixed metadata, never provider details. */}
 return Response.json(healthResult(ready,process.env.VERCEL_GIT_COMMIT_SHA),{status:ready?200:503,headers:{'Cache-Control':'private, no-store'}});
}
