// Isolated Next.js production build + loopback Auth/PostgREST transport fixture.
// Real API validation, session verification calls, SQL roles/RLS and RPCs run unchanged.
// This is controlled synthetic transport, never a Supabase/Vercel production acceptance claim.
import fs from 'node:fs/promises';import path from 'node:path';import http from 'node:http';import net from 'node:net';import {spawn,execFileSync} from 'node:child_process';import {once} from 'node:events';import {randomBytes,createHmac,timingSafeEqual,randomUUID} from 'node:crypto';import {pathToFileURL} from 'node:url';import assert from 'node:assert/strict';
import {load,summary} from './metrics.mjs';
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
async function freePort(){const s=net.createServer();await new Promise(r=>s.listen(0,'127.0.0.1',r));const p=s.address().port;await new Promise(r=>s.close(r));return p;}
const functions={
 consume_request_limit:{role:'service_role',keys:['subject_hash','scope'],sql:'select public.consume_request_limit($1,$2) r'},
 operations_probe:{role:'anon',keys:[],sql:'select public.operations_probe() r'},
 record_runtime_fault:{role:'service_role',keys:['source_scope'],sql:'select public.record_runtime_fault($1) r'},
 checkout_items:{keys:['org','branch','search_text','page_number','scan_only'],sql:'select public.checkout_items($1,$2,$3,$4,$5) r'},
 owner_dashboard:{keys:['org','branch','first_day','last_day','branch_page'],sql:'select public.owner_dashboard($1,$2,$3::date,$4::date,$5) r'},
 finalize_checkout:{keys:['org','branch','sale','lines','discount','discount_note','payment_method','tendered','payment_reference','customer','customer_ref'],sql:'select public.finalize_checkout($1,$2,$3,$4::jsonb,$5,$6,$7,$8,$9,$10,$11) r'},
};
export async function httpPilot({admin,runtime,port,shops}){
 const pg=(await import(pathToFileURL(path.join(process.env.STOCK_TEST_RUNTIME,'node_modules/pg/lib/index.js')))).default;
 const pool=new pg.Pool({host:'127.0.0.1',port,user:'postgres',password:admin.connectionParameters.password,database:'postgres',max:10});
 const secret=randomBytes(32),pub='synthetic-public-key',service='synthetic-service-key';let delayMs=40,delayNextWrite=0,authCalls=0,rpcCalls=0;
 const exp=Math.floor(Date.now()/1000)+7200;
 const tokens=shops.map(s=>{const parts=[Buffer.from(JSON.stringify({alg:'HS256',typ:'JWT'})).toString('base64url'),Buffer.from(JSON.stringify({sub:s.owner,exp,iat:exp-7200,role:'authenticated',aud:'authenticated'})).toString('base64url')];return parts.join('.')+'.'+createHmac('sha256',secret).update(parts.join('.')).digest('base64url');});
 const user=(s)=>({id:s.owner,email:'synthetic@example.invalid',email_confirmed_at:'2026-01-01T00:00:00Z',aud:'authenticated',role:'authenticated',app_metadata:{provider:'email'},user_metadata:{}});
 function identify(req){const token=req.headers.authorization?.replace(/^Bearer /,'');if(!token)return -1;const i=tokens.indexOf(token);if(i<0)return -1;const [a,b,signature]=token.split('.');const claims=JSON.parse(Buffer.from(b,'base64url'));if(claims.sub!==shops[i].owner||claims.exp<=Date.now()/1000)return -1;const expected=createHmac('sha256',secret).update(a+'.'+b).digest();const actual=Buffer.from(signature,'base64url');return actual.length===expected.length&&timingSafeEqual(actual,expected)?i:-1;}
 const bridge=http.createServer(async(req,res)=>{
  const send=(status,data)=>{res.writeHead(status,{'Content-Type':'application/json'});res.end(JSON.stringify(data));};
  const route=new URL(req.url,'http://localhost').pathname,who=identify(req);
  try{
   if(route==='/auth/v1/user'){authCalls++;await sleep(delayMs);return send(who<0?401:200,who<0?{message:'Invalid synthetic session',code:'bad_jwt'}:user(shops[who]));}
   const name=route.replace('/rest/v1/rpc/',''),f=functions[name];if(!f||!route.startsWith('/rest/v1/rpc/'))return send(404,{message:'Fixture route unavailable'});
   rpcCalls++;const server=req.headers.apikey===service;
   if(f.role==='service_role'&&!server||!f.role&&who<0)return send(403,{message:'Fixture authorization denied',code:'42501'});
   let raw='';for await(const chunk of req){raw+=chunk;if(raw.length>20000)return send(413,{message:'Fixture body limit'});}const body=raw?JSON.parse(raw):{};
   const client=await pool.connect();let result;
   const extra=name==='finalize_checkout'?delayNextWrite:0;if(extra)delayNextWrite=0;
   try{await client.query('begin');await client.query('set local statement_timeout=\'5s\'');await client.query('set local role '+(server?'service_role':who<0?'anon':'authenticated'));await client.query("select set_config('request.jwt.claim.sub',$1,true)",[who<0?'':shops[who].owner]);await client.query("select set_config('request.jwt.claims',$1,true)",[JSON.stringify({aal:'aal1'})]);result=(await client.query(f.sql,f.keys.map(k=>k==='lines'?JSON.stringify(body[k]):body[k]))).rows[0].r;await client.query('commit');}
   catch(e){await client.query('rollback');await sleep(delayMs);return send(e.code==='42501'?403:400,{code:e.code||'XX000',message:e.message});}
   finally{client.release();}
   await sleep(delayMs+extra);send(200,result??null);
  }catch{if(!res.headersSent)send(500,{code:'XX000',message:'Synthetic transport failed'});}
 });
 await new Promise(r=>bridge.listen(0,'127.0.0.1',r));const bridgeOrigin='http://127.0.0.1:'+bridge.address().port;
 const workBase=path.resolve('.perf-work');await fs.mkdir(workBase,{recursive:true,mode:0o700});const work=await fs.mkdtemp(path.join(workBase,'run-'));
 const nextCli=path.resolve('node_modules/next/dist/bin/next');const outputs=[];
 try{
  for(const mode of (process.env.PERF_COMPARE==='1'?['baseline','optimized']:['optimized'])){
   const source=path.join(work,mode);await fs.mkdir(source);
   for(const name of ['app','components','lib','public','proxy.ts','instrumentation.ts','package.json','package-lock.json','tsconfig.json','next-env.d.ts'])await fs.cp(path.resolve(name),path.join(source,name),{recursive:true});
   await fs.symlink(path.resolve('node_modules'),path.join(source,'node_modules'),'dir');
   if(mode==='baseline')await fs.writeFile(path.join(source,'proxy.ts'),execFileSync('git',['show','731e08f:proxy.ts'],{encoding:'utf8'}));
   const appPort=await freePort(),origin='http://127.0.0.1:'+appPort;
   const env={PATH:process.env.PATH,TMPDIR:process.env.TMPDIR,NODE_ENV:'production',NEXT_TELEMETRY_DISABLED:'1',NEXT_PUBLIC_SUPABASE_URL:bridgeOrigin,NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY:pub,SUPABASE_SECRET_KEY:service,NEXT_PUBLIC_SITE_URL:origin,VERCEL:'1',VERCEL_GIT_COMMIT_SHA:'0000000000000000000000000000000000000000'};
   const logFile=await fs.open(path.join(source,'build.log'),'w',0o600);
   const build=spawn(process.execPath,[nextCli,'build','--webpack'],{cwd:source,env,stdio:['ignore',logFile.fd,logFile.fd]});
   const [code]=await once(build,'close');await logFile.close();if(code!==0){const log=await fs.readFile(path.join(source,'build.log'),'utf8');console.error(log.slice(-3500));throw Error('Isolated production build failed.');}
   const serverLog=await fs.open(path.join(source,'server.log'),'w',0o600);
   const server=spawn(process.execPath,[nextCli,'start','--hostname','127.0.0.1','--port',String(appPort)],{cwd:source,env,stdio:['ignore',serverLog.fd,serverLog.fd]});
   const closed=once(server,'close').catch(()=>{});
   const cookie=n=>'sb-127-auth-token=base64-'+Buffer.from(JSON.stringify({access_token:tokens[n],refresh_token:randomUUID(),expires_at:exp,expires_in:7200,token_type:'bearer',user:user(shops[n])})).toString('base64url');
   const headers=n=>({Cookie:cookie(n),'x-forwarded-for':'192.0.2.'+(n+1)});
   const today=(await admin.query("select (now() at time zone 'Asia/Karachi')::date::text as today")).rows[0].today;const firstDay=process.env.PERF_EXTENDED==='1'?(await admin.query("select ($1::date-6)::text as first",[today])).rows[0].first:today;
   const endpoint=(type,n)=>'/api/'+(type==='checkout'?'checkout?'+new URLSearchParams({org:shops[n].org,branch:shops[n].branches[0],q:'',page:'1',scan:'0'}):'dashboard?'+new URLSearchParams({org:shops[n].org,from:firstDay,until:today}));
   try{
    let ready=false;for(let n=0;n<100;n++){try{const r=await fetch(origin+'/sign-in');if(r.status===200){await r.text();ready=true;break;}}catch{}await sleep(100);}assert.ok(ready,'Isolated application must start');
    const results=[];
    for(const type of ['checkout','dashboard']){
     for(let n=0;n<5;n++){const r=await fetch(origin+endpoint(type,n),{headers:headers(n)});if(r.status!==200)console.error('HTTP fixture status',r.status,(await r.text()).slice(0,500));assert.equal(r.status,200);await r.text();}
     authCalls=0;rpcCalls=0;
     const samples=await load({workers:5,count:20,request:async n=>{const r=await fetch(origin+endpoint(type,n),{headers:headers(n),signal:AbortSignal.timeout(5000)});assert.equal(r.status,200);assert.ok(r.headers.get('cache-control')?.includes('no-store'));const body=await r.json();assert.ok(type==='checkout'?Array.isArray(body.rows):body.financial);}});
     results.push({name:type,authCalls,rpcCalls,...summary(samples)});console.log('PERF HTTP',mode,JSON.stringify(results.at(-1)));
    }
    const guest=await fetch(origin+endpoint('checkout',0),{headers:{'x-forwarded-for':'192.0.2.100'}});assert.equal(guest.status,401);await guest.text();
    const invalid=await fetch(origin+endpoint('checkout',1),{headers:headers(0)});assert.equal(invalid.status,403,'Cross-tenant reads remain denied');await invalid.text();
    let slowNetwork;
    if(mode==='optimized'){
     delayMs=600;const start=performance.now(),slow=await fetch(origin+endpoint('checkout',0),{headers:headers(0),signal:AbortSignal.timeout(5000)});assert.equal(slow.status,200);await slow.json();const delayedReadMs=performance.now()-start;assert.ok(delayedReadMs>=1700);delayMs=40;
     const s=shops[0],sale=randomUUID(),payload={organizationId:s.org,branchId:s.branches[0],saleId:sale,lines:[{variantId:s.product,quantity:1,expectedPricePaisa:10000,expectedVersion:1}],discountPaisa:0,discountReason:'',method:'cash',tenderedPaisa:10000,paymentReference:'',customer:'',customerReference:''};
     const post=(body,timeout=5000)=>fetch(origin+'/api/checkout',{method:'POST',headers:{...headers(0),Origin:origin,'Content-Type':'application/json'},body:JSON.stringify(body),signal:AbortSignal.timeout(timeout)});
     const before=Number((await admin.query('select sum(quantity) n from public.stock_movements where organization_id=$1 and branch_id=$2 and product_id=$3',[s.org,s.branches[0],s.product])).rows[0].n);
     delayNextWrite=1000;await assert.rejects(post(payload,300));
     const retry=await post(payload);assert.equal(retry.status,200);assert.equal((await retry.json()).replayed,true);
     const retained=(await admin.query('select (select count(*) from public.sales where id=$1) sales,(select count(*) from public.sale_payments where sale_id=$1) payments,(select count(*) from public.stock_movements where document_id=$1) movements',[sale])).rows[0];assert.deepEqual(Object.values(retained).map(Number),[1,1,1]);
     const after=Number((await admin.query('select sum(quantity) n from public.stock_movements where organization_id=$1 and branch_id=$2 and product_id=$3',[s.org,s.branches[0],s.product])).rows[0].n);assert.equal(after,before-1);
     // Put exactly three available units through the real adjustment RPC, then race twenty HTTP checkouts.
     await admin.query("select set_config('request.jwt.claim.sub',$1,false)",[s.owner]);await admin.query("select public.post_manual_stock($1,$2,$3,'adjustment',$4::jsonb,'Performance oversell fixture')",[s.org,s.branches[0],randomUUID(),JSON.stringify([{variantId:s.product,quantity:3-after,expectedQuantity:after}])]);
     const ids=Array.from({length:20},()=>randomUUID()),races=await Promise.all(ids.map(async id=>{const r=await post({...payload,saleId:id});await r.json();return r.status;}));assert.equal(races.filter(x=>x===200).length,3);assert.equal(races.filter(x=>x===400).length,17);
     const balance=Number((await admin.query('select sum(quantity) n from public.stock_movements where organization_id=$1 and branch_id=$2 and product_id=$3',[s.org,s.branches[0],s.product])).rows[0].n);assert.equal(balance,0);
     assert.equal(Number((await admin.query('select count(*) n from public.sales where id=any($1::uuid[])',[ids])).rows[0].n),3);
     assert.equal(Number((await admin.query('select count(*) n from public.sale_payments where sale_id=any($1::uuid[])',[ids])).rows[0].n),3);
     assert.equal(Number((await admin.query('select count(*) n from public.stock_movements where document_id=any($1::uuid[])',[ids])).rows[0].n),3);
     slowNetwork={providerDelayPerCallMs:600,delayedReadMs,committedWriteResponseLost:true,sameIntentRetryPostedOnce:true,concurrentHttpSales:{requests:20,available:3,succeeded:3,insufficient:17,remaining:0}};
    }
    outputs.push({mode,compiler:'webpack_production',transport:'loopback_fixture_with_real_sql_and_session_verification',providerDelayPerCallMs:40,results,crossTenantDenied:true,slowNetwork});
    if(mode==='optimized'&&process.env.PERF_ENFORCE_TARGET==='1')assert.ok(results.every(r=>r.passed),'Controlled authenticated HTTP read budget failed');
   }finally{server.kill('SIGTERM');await closed;await serverLog.close();}
  }
  return outputs;
 }finally{await new Promise(r=>bridge.close(r));await pool.end();await fs.rm(work,{recursive:true,force:true});}
}
