// Bounded, read-only live sampling. Public probes are never labeled authenticated pilot reads.
import fs from 'node:fs/promises';import {summary} from './metrics.mjs';
const origin=process.env.TEST_BASE_URL||'https://retalivo.vercel.app',u=new URL(origin);
if(u.origin!==origin||u.username||u.password||!['https://retalivo.vercel.app'].includes(origin))throw Error('Live sampling is restricted to the Retalivo production origin.');
const scenarios=[{name:'health_public',path:'/api/health',status:200,count:20},{name:'sign_in_public',path:'/sign-in',status:200,count:12}];
let session;
if(process.env.PERF_SESSION_FILE){
 const file=process.env.PERF_SESSION_FILE,stat=await fs.stat(file);if(stat.mode&0o077)throw Error('Session file must be private (mode 0600).');
 session=JSON.parse(await fs.readFile(file,'utf8'));
 if(typeof session.cookie!=='string'||session.cookie.length>16000||!/^[-a-zA-Z0-9_=;,.%+/]+$/.test(session.cookie.replaceAll(' ',''))||![session.org,session.branch].every(s=>/^[a-f0-9-]{36}$/.test(s)))throw Error('Invalid private session fixture.');
 scenarios.push({name:'checkout_authenticated',path:'/api/checkout?'+new URLSearchParams({org:session.org,branch:session.branch,q:'',page:'1',scan:'0'}),status:200,count:30});
}
const results=[];
for(const s of scenarios){
 const samples=[];let region;
 for(let n=0;n<s.count+2;n++){
  const start=performance.now();let ok=false;
  try{const r=await fetch(origin+s.path,{headers:session?{Cookie:session.cookie}:{},signal:AbortSignal.timeout(12000)});region=r.headers.get('x-vercel-id')?.split('::').slice(0,-1).join('::');const body=await r.text();ok=r.status===s.status&&(s.name==='health_public'?JSON.parse(body).status==='ok':s.name.endsWith('_authenticated')?Array.isArray(JSON.parse(body).rows):body.includes('Welcome back.'));}
  catch{/* Count every failure; no sensitive response is logged. */}
  const row={ok,ms:performance.now()-start};if(n<2){if(n===0)s.firstSampleMs=row.ms;}else samples.push(row);
  await new Promise(r=>setTimeout(r,150));
 }
 results.push({name:s.name,classification:s.name.endsWith('_authenticated')?'authenticated_checkout_read':'public_observation_not_pilot_acceptance',firstSampleMs:s.firstSampleMs,region,...summary(samples)});
}
const report={kind:'production_read_only_observation',at:new Date().toISOString(),authenticatedCoverage:session?'checkout_only':'not_run_no_active_session_supplied',results};
if(process.env.PERF_REPORT_FILE)await fs.writeFile(process.env.PERF_REPORT_FILE,JSON.stringify(report,null,2)+'\n');
console.log(JSON.stringify(report));
if(results.some(r=>r.failures))process.exitCode=1;
if(process.env.PERF_ENFORCE_AUTH_TARGET==='1'&&(!session||results.filter(r=>r.classification==='authenticated_checkout_read').some(r=>!r.passed)))process.exitCode=1;
