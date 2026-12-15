import fs from 'node:fs/promises';import assert from 'node:assert/strict';import {randomUUID} from 'node:crypto';
import {seedPilot} from './seed.mjs';import {load,summary} from './metrics.mjs';
export async function runPilot({admin,runtime,port}){
 assert.equal(admin.connectionParameters.host,'127.0.0.1');
 const shops=await seedPilot(admin),clients=[];
 try{
  for(let n=0;n<5;n++){const c=runtime.getPgClient('postgres','127.0.0.1');await c.connect();await c.query("set statement_timeout='2s'");await c.query('set role authenticated');await c.query("select set_config('request.jwt.claim.sub',$1,false)",[shops[n].owner]);clients.push(c);}
  const results=[];const today=(await admin.query("select (now() at time zone 'Asia/Karachi')::date::text as today")).rows[0].today;const firstDay=process.env.PERF_EXTENDED==='1'?(await admin.query("select ($1::date-6)::text as first",[today])).rows[0].first:today;
  const scenarios=[
   ['checkout','select public.checkout_items($1,$2,$3,1,false) r',s=>[s.org,s.branches[0],'']],
   ['barcode','select public.checkout_items($1,$2,$3,1,true) r',s=>[s.org,s.branches[0],'99000000001']],
   ['catalog','select public.search_catalog($1,$2,$3,$4,1) r',s=>[s.org,'','','active']],
   ['stock','select public.stock_overview($1,$2,$3,1) r',s=>[s.org,s.branches[0],'']],
   ['dashboard','select public.owner_dashboard($1,$2,$3::date,$4::date,1) r',s=>[s.org,null,firstDay,today]],
  ];
  for(const [name,sql,args] of scenarios){
   const cold=performance.now();let firstSampleError=null;try{await clients[0].query(sql,args(shops[0]));}catch(e){firstSampleError=e.code;}const firstSampleMs=performance.now()-cold;
   const samples=await load({workers:5,count:20,request:async worker=>{const r=(await clients[worker].query(sql,args(shops[worker]))).rows[0].r;assert.ok(r);if(name==='barcode')assert.equal(r.total,1);}});
   results.push({name,firstSampleMs,firstSampleError,...summary(samples)});console.log('PERF database',JSON.stringify(results.at(-1)));
  }
  const report={kind:'disposable_database_pilot',at:new Date().toISOString(),profile:{shops:5,branches:10,variants:5000,invoices:15000,saleLines:30000,stockMovements:40000,concurrentClients:5,warmRequestsPerScenario:100,...(process.env.PERF_EXTENDED==='1'?{employees:125,attendanceSessions:3750,creditInvoices:500,dashboardRangeDays:7}:{})},results};
  if(process.env.PERF_HTTP==='1'){const {httpPilot}=await import('./http-pilot.mjs');report.http=await httpPilot({admin,runtime,port,shops});}
  if(process.env.PERF_REPORT_FILE)await fs.writeFile(process.env.PERF_REPORT_FILE,JSON.stringify(report,null,2)+'\n');
  console.log('PERF pilot report',JSON.stringify(report));
  if(process.env.PERF_ENFORCE_TARGET==='1')assert.ok(results.every(r=>r.passed),'Pilot database read budget failed; inspect the saved report.');
 }finally{for(const c of clients)await c.end();}
}
