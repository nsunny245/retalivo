import {NextResponse} from 'next/server';
import {z} from 'zod';
import {authenticatedRequest,databaseError} from '@/lib/http';
import {verifiedSession} from '@/lib/supabase/server';
import {transferInput} from '@/lib/transfers';
export async function POST(request:Request){
 const s=await authenticatedRequest(request);if(s.error)return s.error;
 let parsed;try{if(Number(request.headers.get('content-length')||0)>12000)throw Error();const body=await request.text();if(body.length>12000)throw Error();parsed=transferInput.safeParse(JSON.parse(body));}catch{return NextResponse.json({error:'Invalid transfer request.'},{status:400});}
 if(!parsed.success)return NextResponse.json({error:'Check branches, distinct items, whole quantities and reason.'},{status:400});
 const v=parsed.data;
 const r=v.operation==='create'?await s.client.rpc('create_inventory_transfer',{org:v.organizationId,transfer:v.transferId,source_branch:v.sourceId,destination_branch:v.destinationId,lines:v.lines,post_reason:v.reason}):await s.client.rpc('act_inventory_transfer',{org:v.organizationId,transfer:v.transferId,request_id:v.requestId,operation:v.operation,lines:v.lines,post_reason:v.reason});
 if(r.error){const e=databaseError(r.error);return NextResponse.json({...await e.json(),errorCode:r.error.code},{status:e.status});}
 return NextResponse.json({ok:true,...r.data},{headers:{'Cache-Control':'private, no-store'}});
}
export async function GET(request:Request){
 const {client,user}=await verifiedSession();if(!client||!user)return NextResponse.json({error:'Sign in with a verified account.'},{status:401});
 const p=new URL(request.url).searchParams;
 const f=z.object({org:z.uuid(),branch:z.uuid(),q:z.string().max(120),page:z.coerce.number().int().min(1).max(100000)}).safeParse({org:p.get('org'),branch:p.get('branch'),q:p.get('q')||'',page:p.get('page')||1});
 if(!f.success)return NextResponse.json({error:'Check item search filters.'},{status:400});
 const r=await client.rpc('stock_overview',{org:f.data.org,branch:f.data.branch,search_text:f.data.q,page_number:f.data.page});if(r.error)return databaseError(r.error);
 return NextResponse.json(r.data,{headers:{'Cache-Control':'private, no-store'}});
}
