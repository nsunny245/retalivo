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
 let cutover,legacySale;
 for(const file of (await fs.readdir('supabase/migrations')).filter(f=>f.endsWith('.sql')).sort()){
  if(file==='0012_receiving.sql'){
   const user=randomUUID(),style=randomUUID(),variant=randomUUID();await admin.query('insert into auth.users(id,email,email_confirmed_at,aud,role) values($1,$2,now(),$3,$3)',[user,'valuation-cutover@example.invalid','authenticated']);await admin.query("select set_config('request.jwt.claim.sub',$1,false)",[user]);const org=(await admin.query("select public.bootstrap_organization('Valuation cutover fixture','Main','Asia/Karachi') org")).rows[0].org;const branch=(await admin.query('select id from public.branches where organization_id=$1',[org])).rows[0].id;await admin.query("update public.subscriptions set state='active',expires_at=now()+interval '1 day' where organization_id=$1",[org]);await admin.query("select public.save_catalog_style($1,$2,0,'Cutover variant','',true,'Cutover fixture style')",[org,style]);await admin.query("select public.save_catalog_variant($1,$2,$3,0,'CUTOVER','','','',1000,500,true,'Cutover fixture variant')",[org,style,variant]);await admin.query("select inventory_private.post_document($1,$2,$3,'opening',$4::jsonb,'Pre-valuation opening fixture',null)",[org,branch,randomUUID(),JSON.stringify([{variantId:variant,quantity:3,expectedQuantity:0}])]);cutover={org,branch,variant};
  }
  if(file==='0015_checkout.sql'){
   legacySale=randomUUID();const owner=(await admin.query("select user_id from public.memberships where organization_id=$1 and role='owner' limit 1",[cutover.org])).rows[0].user_id;
   await admin.query('insert into public.sales(id,organization_id,branch_id,idempotency_key,total_paisa,method,created_by) values($1,$2,$3,$1,900,$4,$5)',[legacySale,cutover.org,cutover.branch,'cash',owner]);
   await admin.query('insert into public.sale_lines(organization_id,sale_id,product_id,quantity,price_paisa,cost_paisa) values($1,$2,$3,2,450,123)',[cutover.org,legacySale,cutover.variant]);
  }
  await admin.query(await fs.readFile('supabase/migrations/'+file,'utf8'));
 }
 const migrated=(await admin.query('select quantity,value_paisa::text value from inventory_private.valuation_cutover where organization_id=$1',[cutover.org])).rows[0];assert.equal(Number(migrated.quantity),3);assert.equal(migrated.value,'1500');const estimated=(await admin.query('select estimated from inventory_private.stock_values where organization_id=$1',[cutover.org])).rows[0].estimated;assert.equal(estimated,true);console.log('PASS valuation cutover preserves existing stock and explicitly marks catalog-cost estimates');

 const legacy=(await admin.query('select s.record_source,c.total_cost_paisa::text cost from public.sales s join inventory_private.sale_costs c on c.sale_id=s.id where s.id=$1',[legacySale])).rows[0];assert.equal(legacy.record_source,'legacy');assert.equal(legacy.cost,'246');assert.equal(Number((await admin.query('select count(*) n from public.sale_payments where sale_id=$1',[legacySale])).rows[0].n),0);console.log('PASS legacy sale migration preserves costs privately without inventing payments');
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
 // Receiving uses the same mutex; actual costs and quantities must advance together.
 await identity(a,'owner');await identity(b,'owner');
 async function receive(c,{document=randomUUID(),reference=randomUUID(),quantity=1,cost=1}={}){return (await c.query('select public.post_purchase_receipt($1,$2,$3,$4,$5,$6::jsonb,$7) result',[ids.org,ids.branch,document,'Concurrent supplier fixture',reference,JSON.stringify([{variantId:ids.blank_variant,quantity,unitCostPaisa:cost}]),'Concurrent delivery fixture'])).rows[0].result;}
 async function carrying(){return (await admin.query('select value_paisa::text value from inventory_private.stock_values where organization_id=$1 and branch_id=$2 and product_id=$3',[ids.org,ids.branch,ids.blank_variant])).rows[0].value;}
 const sameReceipt={document:randomUUID(),reference:'SAME-DELIVERY',quantity:3,cost:10001};await a.query('begin');await receive(a,sameReceipt);await b.query('begin');const receiptRetry=receive(b,sameReceipt);await waitForLock();await a.query('commit');assert.equal((await receiptRetry).replayed,true);await b.query('commit');assert.equal(await balance('blank_variant'),3);assert.equal(await carrying(),'30003');
 console.log('PASS concurrent receiving retry: one receipt, one stock addition and one exact valuation update');
 await a.query('begin');await receive(a,{cost:10002});await b.query('begin');const secondReceipt=receive(b,{cost:10003});await waitForLock();await a.query('commit');await secondReceipt;await b.query('commit');assert.equal(await balance('blank_variant'),5);assert.equal(await carrying(),'50008');
 console.log('PASS concurrent distinct receipts: both costs included without a lost valuation update');
 await a.query('begin');await receive(a,{reference:'DUP-SUPPLIER-INVOICE',cost:200});await b.query('begin');const duplicateInvoice=receive(b,{reference:'dup-supplier-invoice',cost:200}).then(()=>({ok:true}),e=>({code:e.code}));await waitForLock();await a.query('commit');assert.equal((await duplicateInvoice).code,'23505');await b.query('rollback');assert.equal(await balance('blank_variant'),6);assert.equal(await carrying(),'50208');
 console.log('PASS concurrent duplicate supplier reference: second receipt rejected atomically');
 await a.query('begin');await receive(a,{quantity:2,cost:25000});await b.query('begin');const afterReceiptSale=post(b,'blank_variant',-2);await waitForLock();await a.query('commit');await afterReceiptSale;await b.query('commit');assert.equal(await balance('blank_variant'),6);assert.equal(await carrying(),'75156');
 console.log('PASS receipt competing with sale: deduction uses the newly committed weighted cost');
 // Transfer dispatch/receipt must contend on the same organization mutex.
 async function transferAction(c,t,request,operation,lines=[],reason='Concurrent transfer fixture'){return (await c.query('select public.act_inventory_transfer($1,$2,$3,$4,$5::jsonb,$6) result',[ids.org,t,request,operation,JSON.stringify(lines),reason])).rows[0].result;}
 async function draft(quantity){const t=randomUUID();await admin.query('select public.create_inventory_transfer($1,$2,$3,$4,$5::jsonb,$6)',[ids.org,t,ids.branch,ids.branch_two,JSON.stringify([{variantId:ids.blank_variant,quantity}]),'Concurrent transfer fixture']);return t;}
 const transfer=await draft(4),dispatchId=randomUUID();await a.query('begin');await transferAction(a,transfer,dispatchId,'dispatch');await b.query('begin');const dispatchRetry=transferAction(b,transfer,dispatchId,'dispatch');await waitForLock();await a.query('commit');assert.equal((await dispatchRetry).replayed,true);await b.query('commit');assert.equal(await balance('blank_variant'),2);
 console.log('PASS concurrent transfer dispatch retry: one deduction and one transit record');
 const receiptCounts=[{variantId:ids.blank_variant,received:4,damaged:0,missing:0}],receiveId=randomUUID();await a.query('begin');await transferAction(a,transfer,receiveId,'receive',receiptCounts);await b.query('begin');const transferReceiptRetry=transferAction(b,transfer,receiveId,'receive',receiptCounts);await waitForLock();await a.query('commit');assert.equal((await transferReceiptRetry).replayed,true);await b.query('commit');
 const destination=(await admin.query('select sum(quantity)::text q from public.stock_movements where organization_id=$1 and branch_id=$2 and product_id=$3',[ids.org,ids.branch_two,ids.blank_variant])).rows[0];assert.equal(destination.q,'4');
 const values=(await admin.query('select sum(value_paisa)::text value from inventory_private.stock_values where organization_id=$1 and product_id=$2',[ids.org,ids.blank_variant])).rows[0];assert.equal(values.value,'75156');
 console.log('PASS concurrent transfer receipt retry: one addition, exact cross-branch value conservation');
 const lastTransfer=await draft(2);await a.query('begin');await transferAction(a,lastTransfer,randomUUID(),'dispatch');await b.query('begin');const oversold=post(b,'blank_variant',-1).then(()=>({ok:true}),e=>({code:e.code}));await waitForLock();await a.query('commit');assert.equal((await oversold).code,'23514');await b.query('rollback');assert.equal(await balance('blank_variant'),0);
 console.log('PASS dispatch competing with sale: transit stock cannot be sold');
 await a.query('begin');await transferAction(a,lastTransfer,randomUUID(),'receive',[{variantId:ids.blank_variant,received:2,damaged:0,missing:0}]);await b.query('begin');const duplicateTransferReceipt=transferAction(b,lastTransfer,randomUUID(),'receive',[{variantId:ids.blank_variant,received:2,damaged:0,missing:0}]).then(()=>({ok:true}),e=>({code:e.code}));await waitForLock();await a.query('commit');assert.equal((await duplicateTransferReceipt).code,'23514');await b.query('rollback');
 console.log('PASS distinct concurrent receipt references cannot receive a transfer twice');
 // INV-05 counts share stock serialization and exact-retry rules.
 async function countSnapshot(){return (await admin.query('select coalesce(sum(quantity),0)::text qty,coalesce(max(ledger_sequence),0)::text seq from public.stock_movements where organization_id=$1 and branch_id=$2 and product_id=$3',[ids.org,ids.branch,ids.blank_variant])).rows[0];}
 async function count(c,id,qty,snapshot){return (await c.query('select public.submit_inventory_count($1,$2,$3,$4::jsonb,$5) result',[ids.org,ids.branch,id,JSON.stringify([{variantId:ids.blank_variant,countedQuantity:qty,expectedQuantity:Number(snapshot.qty),expectedSequence:snapshot.seq}]),'Concurrent physical count fixture'])).rows[0].result;}
 const sameCount=randomUUID(),emptySnapshot=await countSnapshot();await a.query('begin');await count(a,sameCount,2,emptySnapshot);await b.query('begin');const countRetry=count(b,sameCount,2,emptySnapshot);await waitForLock();await a.query('commit');assert.equal((await countRetry).replayed,true);await b.query('commit');assert.equal(await balance('blank_variant'),2);
 console.log('PASS concurrent identical count: one adjustment, one count and one valuation update');
 const beforeCount=await countSnapshot();await a.query('begin');await count(a,randomUUID(),1,beforeCount);await b.query('begin');const staleSale=post(b,'blank_variant',-2).then(()=>({ok:true}),e=>({code:e.code}));await waitForLock();await a.query('commit');assert.equal((await staleSale).code,'23514');await b.query('rollback');assert.equal(await balance('blank_variant'),1);
 console.log('PASS count competing with sale: adjusted stock cannot be oversold');
 const beforeImport=await countSnapshot(),staleCountId=randomUUID();await a.query('begin');await receive(a,{quantity:1,cost:1});await b.query('begin');const staleImport=count(b,staleCountId,0,beforeImport).then(()=>({ok:true}),e=>({code:e.code}));await waitForLock();await a.query('commit');assert.equal((await staleImport).code,'23514');await b.query('rollback');assert.equal(Number((await admin.query('select count(*) n from public.inventory_counts where id=$1',[staleCountId])).rows[0].n),0);
 console.log('PASS count snapshot racing a receipt: stale import rejected with no count or movement');
 const beforeRevoke=await countSnapshot();await identity(b,'manager');await a.query('begin');await a.query('select id from public.organizations where id=$1 for update',[ids.org]);await a.query('delete from public.branch_grants where organization_id=$1 and user_id=$2 and branch_id=$3',[ids.org,ids.manager,ids.branch]);await b.query('begin');const revokedCount=count(b,randomUUID(),1,beforeRevoke).then(()=>({ok:true}),e=>({code:e.code}));await waitForLock();await a.query('commit');assert.equal((await revokedCount).code,'42501');await b.query('rollback');await identity(b,'owner');
 console.log('PASS count permission revoked during lock wait: queued manager submission denied');
 await admin.query('select public.save_inventory_setting($1,$2,$3,null,null,true,0,$4)',[ids.org,ids.branch,randomUUID(),'Require approval for concurrency fixture']);
 const pendingCount=randomUUID();await count(admin,pendingCount,1,await countSnapshot());const decisionId=randomUUID();
 async function approve(c,request){return (await c.query('select public.decide_inventory_count($1,$2,$3,$4,$5) result',[ids.org,pendingCount,request,'approve','Concurrent owner approval fixture'])).rows[0].result;}
 await a.query('begin');await approve(a,decisionId);await b.query('begin');const decisionRetry=approve(b,decisionId);await waitForLock();await a.query('commit');assert.equal((await decisionRetry).replayed,true);await b.query('commit');assert.equal(await balance('blank_variant'),1);
 console.log('PASS concurrent owner approval retry: count posts once');
 // POS-01 races the complete invoice/payment/stock transaction, not only ledger writes.
 await identity(a,'owner');await identity(b,'owner');await receive(admin,{quantity:2,cost:123});
 async function checkout(c,sale,quantity=1,price=100,version=1){return (await c.query('select public.finalize_checkout($1,$2,$3,$4::jsonb,0,$5,$6,$7,$5,$5,$5) result',[ids.org,ids.branch,sale,JSON.stringify([{variantId:ids.blank_variant,quantity,expectedPricePaisa:price,expectedVersion:version}]),'','cash',quantity*price])).rows[0].result;}
 const sameSale=randomUUID();await a.query('begin');await checkout(a,sameSale);await b.query('begin');const sameSaleRetry=checkout(b,sameSale);await waitForLock();await a.query('commit');assert.equal((await sameSaleRetry).replayed,true);await b.query('commit');
 assert.equal(Number((await admin.query('select count(*) n from public.sale_payments where sale_id=$1',[sameSale])).rows[0].n),1);assert.equal(await balance('blank_variant'),2);
 console.log('PASS concurrent checkout retry: one invoice, payment, deduction and cost snapshot');
 const winner=randomUUID(),loserSale=randomUUID();await a.query('begin');await checkout(a,winner,2);await b.query('begin');const soldOut=checkout(b,loserSale,2).then(()=>({ok:true}),e=>({code:e.code}));await waitForLock();await a.query('commit');assert.equal((await soldOut).code,'23514');await b.query('rollback');assert.equal(await balance('blank_variant'),0);assert.equal(Number((await admin.query('select count(*) n from public.sales where id=$1',[loserSale])).rows[0].n),0);assert.equal(Number((await admin.query('select count(*) n from public.sale_payments where sale_id=$1',[loserSale])).rows[0].n),0);
 console.log('PASS competing complete checkouts: last units sold once; losing invoice/payment rolled back');
 await receive(admin,{quantity:2,cost:123});await a.query('begin');await a.query('select public.save_catalog_variant($1,$2,$3,1,$4,$5,$5,$5,101,0,true,$6)',[ids.org,ids.blank_style,ids.blank_variant,'','','Concurrent price change fixture']);await b.query('begin');const stalePrice=checkout(b,randomUUID()).then(()=>({ok:true}),e=>({code:e.code}));await waitForLock();await a.query('commit');assert.equal((await stalePrice).code,'23514');await b.query('rollback');
 console.log('PASS catalog price changed during checkout wait: stale cart rejected');
 await admin.query('insert into public.branch_grants(organization_id,user_id,branch_id) values($1,$2,$3)',[ids.org,ids.cashier,ids.branch]);await identity(b,'cashier');await a.query('begin');await a.query('select id from public.organizations where id=$1 for update',[ids.org]);await a.query('delete from public.branch_grants where organization_id=$1 and user_id=$2',[ids.org,ids.cashier]);await b.query('begin');const deniedCheckout=checkout(b,randomUUID(),1,101,2).then(()=>({ok:true}),e=>({code:e.code}));await waitForLock();await a.query('commit');assert.equal((await deniedCheckout).code,'42501');await b.query('rollback');
 console.log('PASS cashier grant revoked during checkout wait: queued sale denied');
 console.log('PASS isolated PostgreSQL migration, regression and concurrency checks');
}finally{
 await Promise.allSettled(clients.map(c=>c.end()));await runtime.stop();await fs.rm(root,{recursive:true,force:true});
}
