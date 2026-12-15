import {randomUUID} from 'node:crypto';
import fs from 'node:fs/promises';
import assert from 'node:assert/strict';
// Bulk history is synthetic and created only inside the disposable harness. Posting tests use real RPCs.
export async function seedPilot(admin){
 const shops=[];
 for(let n=0;n<5;n++){
  const owner=randomUUID(),org=randomUUID(),branches=[randomUUID(),randomUUID()];
  await admin.query('insert into auth.users(id,email,email_confirmed_at,aud,role) values($1,$2,now(),$3,$3)',[owner,`perf-${n}@example.invalid`,'authenticated']);
  await admin.query('insert into public.organizations(id,name,status) values($1,$2,$3)',[org,`PERF synthetic shop ${n}`,'active']);
  await admin.query("insert into public.memberships values($1,$2,'owner')",[org,owner]);
  await admin.query("insert into public.subscriptions values($1,'active',now()+interval '30 days',5,200)",[org]);
  for(let b=0;b<2;b++)await admin.query('insert into public.branches(id,organization_id,name) values($1,$2,$3)',[branches[b],org,`Synthetic branch ${b}`]);
  shops.push({owner,org,branches});
 }
 await admin.query('begin');await admin.query('set local session_replication_role=replica');
 await admin.query('create temporary table perf_shops(n int,org uuid,owner_id uuid,b1 uuid,b2 uuid)');
 for(let n=0;n<shops.length;n++){const s=shops[n];await admin.query('insert into perf_shops values($1,$2,$3,$4,$5)',[n,s.org,s.owner,...s.branches]);}
 await admin.query(`
 create temporary table perf_variants as select s.*,i,gen_random_uuid() style,gen_random_uuid() product from perf_shops s cross join generate_series(1,1000) i;
 insert into public.product_styles(id,organization_id,name,category) select style,org,'Performance item '||lpad(i::text,4,'0'),'Synthetic' from perf_variants;
 insert into public.products(id,organization_id,style_id,name,sku,barcode,price_paisa,size,color) select product,org,style,'Performance item '||lpad(i::text,4,'0'),'PERF-'||lpad(i::text,4,'0'),'990'||lpad(i::text,8,'0'),10000,'M','Blue' from perf_variants;
 insert into public.product_costs select org,product,4000 from perf_variants;
 create temporary table perf_opening as select v.*,b.branch,gen_random_uuid() document from perf_variants v cross join lateral(values(v.b1),(v.b2))b(branch);
 insert into public.stock_documents(id,organization_id,branch_id,kind,actor_id,reason,branch_name,request_payload,posted_at) select document,org,branch,'opening',owner_id,'Synthetic opening history','Synthetic branch','{}',now()-interval '31 days' from perf_opening;
 insert into public.stock_movements(organization_id,branch_id,product_id,quantity,kind,reference,document_id,actor_id,reason,created_at,product_name,sku_snapshot,balance_after,snapshot_source) select org,branch,product,100,'opening',document,document,owner_id,'Synthetic opening history',now()-interval '31 days','Performance item '||lpad(i::text,4,'0'),'PERF-'||lpad(i::text,4,'0'),100,'posted' from perf_opening;
 create temporary table perf_sales as select s.*,i,gen_random_uuid() sale_id,case when i%2=0 then s.b1 else s.b2 end branch,now()-make_interval(days=>i%30,hours=>i%20) posted from perf_shops s cross join generate_series(1,3000)i;
 insert into public.sales(id,organization_id,branch_id,idempotency_key,total_paisa,method,created_by,created_at,invoice_number,organization_name,branch_name,subtotal_paisa,record_source,cash_tendered_paisa) select sale_id,org,branch,sale_id,20000,'cash',owner_id,posted,'PERF-'||i,'Synthetic shop','Synthetic branch',20000,'checkout',20000 from perf_sales;
 create temporary table perf_lines as select s.*,v.product,v.style,v.i variant_number,gen_random_uuid() line_id from perf_sales s cross join generate_series(0,1) k join perf_variants v on v.org=s.org and v.i=((s.i*2+k)%1000)+1;
 insert into public.sale_lines(id,organization_id,sale_id,product_id,quantity,price_paisa,product_name,sku_snapshot,size_snapshot,color_snapshot,line_total_paisa) select line_id,org,sale_id,product,1,10000,'Performance item '||lpad(variant_number::text,4,'0'),'PERF-'||lpad(variant_number::text,4,'0'),'M','Blue',10000 from perf_lines;
 insert into inventory_private.sale_costs select line_id,org,sale_id,product,4000,false from perf_lines;
 insert into public.sale_payments(id,organization_id,sale_id,method,amount_paisa,tendered_paisa,change_paisa,reference,recorded_at) select gen_random_uuid(),org,sale_id,'cash',20000,20000,0,'Synthetic payment',posted from perf_sales;
 insert into public.stock_documents(id,organization_id,branch_id,kind,source_id,actor_id,reason,branch_name,request_payload,posted_at) select sale_id,org,branch,'sale',sale_id,owner_id,'Synthetic invoice movement','Synthetic branch','{}',posted from perf_sales;
 insert into public.stock_movements(organization_id,branch_id,product_id,quantity,kind,reference,document_id,actor_id,reason,created_at,product_name,sku_snapshot,snapshot_source) select org,branch,product,-1,'sale',sale_id,sale_id,owner_id,'Synthetic invoice movement',posted,'Performance item '||lpad(variant_number::text,4,'0'),'PERF-'||lpad(variant_number::text,4,'0'),'posted' from perf_lines;
 insert into inventory_private.stock_values(organization_id,branch_id,product_id,value_paisa,estimated) select organization_id,branch_id,product_id,sum(quantity)*4000,false from public.stock_movements where organization_id in(select org from perf_shops) group by 1,2,3;
 insert into inventory_private.invoice_counters select org,3000 from perf_shops;
 `);
 if(process.env.PERF_EXTENDED==='1')await admin.query(await fs.readFile('scripts/performance/extended-seed.sql','utf8'));
 await admin.query('commit');await admin.query('analyze');
 const integrity=(await admin.query("select count(*)::int n from (select s.id from public.sales s join perf_shops f on f.org=s.organization_id join public.sale_lines l on l.sale_id=s.id group by s.id,s.total_paisa having sum(l.line_total_paisa)<>s.total_paisa union all select m.product_id from public.stock_movements m join perf_shops f on f.org=m.organization_id group by m.product_id,m.branch_id having sum(m.quantity)<0) invalid")).rows[0];assert.equal(integrity.n,0,'Synthetic invoice totals and nonnegative balances must reconcile');
 for(const s of shops){const p=(await admin.query("select id from public.products where organization_id=$1 and sku='PERF-0001'",[s.org])).rows[0];s.product=p.id;}
 return shops;
}
