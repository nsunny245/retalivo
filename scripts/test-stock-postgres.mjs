// Disposable loopback PostgreSQL only. No production URL or Supabase credentials are used.
// Install the pinned runtime outside this repository; see docs/STOCK_LEDGER.md.
import {randomBytes,randomUUID} from 'node:crypto';
import fs from 'node:fs/promises';import os from 'node:os';import path from 'node:path';import net from 'node:net';import {pathToFileURL} from 'node:url';import assert from 'node:assert/strict';
const runtimeDir=process.env.STOCK_TEST_RUNTIME;
if(!runtimeDir)throw Error('Set STOCK_TEST_RUNTIME to a directory containing embedded-postgres@17.6.0-beta.15.');
const {default:EmbeddedPostgres}=await import(pathToFileURL(path.join(runtimeDir,'node_modules/embedded-postgres/dist/index.js')));
const root=await fs.mkdtemp(path.join(os.tmpdir(),'retalivo-stock-test-'));
const port=await new Promise((resolve,reject)=>{const s=net.createServer();s.on('error',reject);s.listen(0,'127.0.0.1',()=>{const port=s.address().port;s.close(()=>resolve(port));});});
const runtime=new EmbeddedPostgres({databaseDir:path.join(root,'db'),user:'postgres',password:randomBytes(24).toString('hex'),port,persistent:false,postgresFlags:['-c','listen_addresses=127.0.0.1'],onLog:()=>{},onError:()=>{}});
const clients=[];
try{
 await runtime.initialise();await runtime.start();
 async function client(){const c=runtime.getPgClient('postgres','127.0.0.1');await c.connect();clients.push(c);return c;}
 const admin=await client();
 await admin.query(`create role anon;create role authenticated;create role service_role bypassrls;create schema auth;create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz,aud text,role text,created_at timestamptz default now());create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;grant usage on schema auth,public to anon,authenticated,service_role;grant execute on function auth.uid() to anon,authenticated,service_role;`);
 for(const file of (await fs.readdir('supabase/migrations')).filter(f=>f.endsWith('.sql')).sort())await admin.query(await fs.readFile('supabase/migrations/'+file,'utf8'));
 for(const file of (await fs.readdir('supabase/tests')).filter(f=>f.endsWith('.sql')).sort()){await admin.query(await fs.readFile('supabase/tests/'+file,'utf8'));console.log('PASS SQL',file);}
 const fixture=(await fs.readFile('supabase/tests/product_catalog.sql','utf8')).split('do $$declare org uuid')[0];
 await admin.query(fixture);const ids=Object.fromEntries((await admin.query('select key,value from cat_ids')).rows.map(r=>[r.key,r.value]));await admin.query('commit');
 const a=await client(),b=await client();
 const pid=(await b.query('select pg_backend_pid() pid')).rows[0].pid;
 async function identity(c,who){await c.query("select set_config('request.jwt.claim.sub',$1,false)",[ids[who]]);}
 async function post(c,v,qty,{kind='sale',document=randomUUID(),source=randomUUID(),expected=null,reason='Concurrent stock test fixture'}={}){return (await c.query('select inventory_private.post_document($1,$2,$3,$4,$5::jsonb,$6,$7) result',[ids.org,ids.branch,document,kind,JSON.stringify([{variantId:ids[v],quantity:qty,expectedQuantity:expected}]),reason,source])).rows[0].result;}
 async function balance(v){return Number((await admin.query('select coalesce(sum(quantity),0) n from public.stock_movements where organization_id=$1 and branch_id=$2 and product_id=$3',[ids.org,ids.branch,ids[v]])).rows[0].n);}
 async function waitForLock(){for(let i=0;i<80;i++){const r=await admin.query('select wait_event_type from pg_stat_activity where pid=$1',[pid]);if(r.rows[0]?.wait_event_type==='Lock')return;await new Promise(r=>setTimeout(r,50));}throw Error('Competing writer did not contend on a database lock.');}
 await identity(admin,'owner');await post(admin,'variant_a',1,{kind:'opening',source:null,expected:0});
 await identity(a,'cashier');await identity(b,'cashier');
 // The first writer holds its uncommitted deduction. The second must actually wait.
 await a.query('begin');await post(a,'variant_a',-1);await b.query('begin');const loser=post(b,'variant_a',-1).then(()=>({ok:true}),e=>({code:e.code}));await waitForLock();await a.query('commit');assert.equal((await loser).code,'23514');await b.query('rollback');assert.equal(await balance('variant_a'),0);
 assert.equal(Number((await admin.query("select count(*) n from public.stock_documents where organization_id=$1 and kind='sale'",[ids.org])).rows[0].n),1);
 console.log('PASS concurrent sales: one succeeds, one is denied, balance is zero, no failed document remains');
 // Concurrent identical requests return the same posting, rather than adding twice.
 await identity(a,'owner');await identity(b,'owner');const retry={kind:'adjustment',document:randomUUID(),source:null,expected:0};
 await a.query('begin');await post(a,'variant_b',5,retry);await b.query('begin');const replay=post(b,'variant_b',5,retry);await waitForLock();await a.query('commit');assert.equal((await replay).replayed,true);await b.query('commit');assert.equal(await balance('variant_b'),5);
 console.log('PASS concurrent identical retry: one document and five units');
 // A stale repeatable-read snapshot cannot bypass stock protection.
 await post(admin,'blank_variant',1,{kind:'opening',source:null,expected:0});await identity(a,'cashier');await identity(b,'cashier');
 await b.query('begin isolation level repeatable read');await b.query('select count(*) from public.stock_movements');await a.query('begin');await post(a,'blank_variant',-1);const stale=post(b,'blank_variant',-1).then(()=>({ok:true}),e=>({code:e.code}));await waitForLock();await a.query('commit');assert.equal((await stale).code,'40001');await b.query('rollback');assert.equal(await balance('blank_variant'),0);
 console.log('PASS repeatable-read stale writer: serialization failure prevents oversell');
 await identity(a,'owner');await identity(b,'owner');await a.query('begin');await post(a,'variant_b',-1,{kind:'adjustment',source:null,expected:5});await b.query('begin');const outdated=post(b,'variant_b',-1,{kind:'adjustment',source:null,expected:5}).then(()=>({ok:true}),e=>({code:e.code}));await waitForLock();await a.query('commit');assert.equal((await outdated).code,'23514');await b.query('rollback');assert.equal(await balance('variant_b'),4);
 console.log('PASS competing manual adjustments: stale expected balance denied');
 // A grant revoked by the lock holder must take effect before the queued stock write.
 await identity(a,'owner');await identity(b,'cashier');await a.query('begin');await a.query('select id from public.organizations where id=$1 for update',[ids.org]);await a.query('delete from public.branch_grants where organization_id=$1 and user_id=$2',[ids.org,ids.cashier]);await b.query('begin');const revoked=post(b,'variant_b',-1).then(()=>({ok:true}),e=>({code:e.code}));await waitForLock();await a.query('commit');assert.equal((await revoked).code,'42501');await b.query('rollback');assert.equal(await balance('variant_b'),4);
 console.log('PASS grant revoked during lock wait: queued stock deduction denied');
 console.log('PASS isolated PostgreSQL migration, regression and concurrency checks');
}finally{
 await Promise.allSettled(clients.map(c=>c.end()));await runtime.stop();await fs.rm(root,{recursive:true,force:true});
}
