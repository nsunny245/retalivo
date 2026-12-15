import {NextResponse} from 'next/server';
import {z} from 'zod';
import {authenticatedRequest,databaseError} from '@/lib/http';
import {verifiedSession} from '@/lib/supabase/server';
import {historyFilters} from '@/lib/stock';
import {inventoryInput,parseCountCsv,positionCsv,movementCsv,type PositionReport,type MovementReport} from '@/lib/inventory';
export async function POST(request:Request){
 const s=await authenticatedRequest(request);if(s.error)return s.error;
 let p;try{if(Number(request.headers.get('content-length')||0)>40000)throw Error();const text=await request.text();if(text.length>40000)throw Error();p=inventoryInput.safeParse(JSON.parse(text));}catch{return NextResponse.json({error:'Invalid inventory request.'},{status:400});}
 if(!p.success)return NextResponse.json({error:'Check inventory fields, quantities, snapshot references and reason.'},{status:400});
 const v=p.data;let r;
 if(v.operation==='preview'){
  const csv=parseCountCsv(v.csv);if(csv.errors.length)return NextResponse.json({valid:false,rows:csv.errors});
  r=await s.client.rpc('preview_inventory_count',{org:v.organizationId,branch:v.branchId,rows:csv.rows});
 }else if(v.operation==='count')r=await s.client.rpc('submit_inventory_count',{org:v.organizationId,branch:v.branchId,count_ref:v.countId,lines:v.lines,post_reason:v.reason});
 else if(v.operation==='decision')r=await s.client.rpc('decide_inventory_count',{org:v.organizationId,count_ref:v.countId,request_id:v.requestId,decision:v.decision,post_reason:v.reason});
 else r=await s.client.rpc('save_inventory_setting',{org:v.organizationId,branch:v.branchId,request_id:v.requestId,variant:v.variantId,threshold:v.threshold,approval:v.requiresApproval,expected_version:v.version,post_reason:v.reason});
 if(r.error){const e=databaseError(r.error);return NextResponse.json({...await e.json(),errorCode:r.error.code},{status:e.status});}
 return NextResponse.json(v.operation==='preview'?r.data:{ok:true,...r.data},{headers:{'Cache-Control':'private, no-store'}});
}
export async function GET(request:Request){
 const {client,user}=await verifiedSession();if(!client||!user)return NextResponse.json({error:'Sign in with a verified account.'},{status:401});
 const p=new URL(request.url).searchParams;
 const f=z.object({org:z.uuid(),branch:z.uuid().optional(),q:z.string().max(120),kind:z.enum(['position','movements']),page:z.coerce.number().int().min(1).max(100000),low:z.enum(['0','1']),format:z.enum(['json','csv'])}).safeParse({org:p.get('org'),branch:p.get('branch')||undefined,q:p.get('q')||'',kind:p.get('kind')||'position',page:p.get('page')||1,low:p.get('low')||'0',format:p.get('format')||'json'});
 if(!f.success)return NextResponse.json({error:'Check inventory report filters.'},{status:400});const v=f.data;let r;
 if(v.kind==='movements'){
  const dates=historyFilters.safeParse({from:p.get('from'),until:p.get('until'),kind:'',page:1});if(!v.branch||!dates.success)return NextResponse.json({error:'Choose a branch and valid period up to 366 days.'},{status:400});
  r=await client.rpc('inventory_movement_report',{org:v.org,branch:v.branch,first_day:dates.data.from,last_day:dates.data.until,search_text:v.q,page_number:v.page,export_all:v.format==='csv'});
 }else r=await client.rpc('inventory_position',{org:v.org,branch:v.branch||null,search_text:v.q,low_only:v.low==='1',page_number:v.page,export_all:v.format==='csv'});
 if(r.error)return databaseError(r.error);
 if(v.format==='csv'){const entitlement=await client.rpc('feature_access',{org:v.org});if(entitlement.error)return databaseError(entitlement.error);if(entitlement.data.exports!==true)return NextResponse.json({error:'Report downloads are paused by subscription entitlement.'},{status:403});}
 if(v.format==='json')return NextResponse.json(r.data,{headers:{'Cache-Control':'private, no-store'}});
 const ownership=await client.rpc('is_owner',{org:v.org});if(ownership.error)return databaseError(ownership.error);
 const csv=v.kind==='position'?positionCsv(r.data as PositionReport,ownership.data===true):movementCsv(r.data as MovementReport);
 return new Response(csv,{headers:{'Content-Type':'text/csv; charset=utf-8','Content-Disposition':`attachment; filename="retalivo-inventory-${v.kind}.csv"`,'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'}});
}
