// Public probes only. No credentials, cookies, customer records or business writes.
import assert from 'node:assert/strict';
export async function monitor(base, fetcher=fetch) {
 const u=new URL(base);if(u.username||u.password||u.search||u.hash||u.pathname!=='/'||(u.protocol!=='https:'&&!['localhost','127.0.0.1'].includes(u.hostname)))throw Error('Use an HTTPS origin without credentials or query parameters.');
 const checks=[['health','/api/health',200],['sign-in','/sign-in',200],['private-api','/api/account',401]];
 for(const [label,path,status] of checks){
  let r;try{r=await fetcher(new URL(path,u),{redirect:'follow',signal:AbortSignal.timeout(12000)});}catch{throw Error(`${label}: network/timeout failure`);}
  assert.equal(r.status,status,`${label}: unexpected HTTP status`);
  assert.ok(r.headers.get('cache-control')?.includes('no-store'),`${label}: caching protection`);
  if(label==='health'){let body;try{body=await r.json();}catch{throw Error('health: invalid response');}assert.equal(body.status,'ok','health: degraded');}
 }
 return {status:'ok',checks:checks.length};
}
if(process.argv[1]&&import.meta.url===(await import('node:url')).pathToFileURL(process.argv[1]).href){
 const attempts=Math.min(3,Math.max(1,Number(process.env.MONITOR_ATTEMPTS)||1));
 for(let attempt=1;attempt<=attempts;attempt++){
  try{const r=await monitor(process.env.TEST_BASE_URL||'https://retalivo.vercel.app');console.log(JSON.stringify({event:'operations_probe',...r,at:new Date().toISOString()}));break;}
  catch(error){if(attempt<attempts){await new Promise(r=>setTimeout(r,20000));continue;}console.error(JSON.stringify({event:'operations_probe_failed',check:error instanceof Error?error.message.split('\n')[0]:'failed',at:new Date().toISOString()}));process.exitCode=1;}
 }
}
