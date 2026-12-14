import {NextResponse} from 'next/server';import {z} from 'zod';
import {verifiedSession} from '@/lib/supabase/server';import {databaseError} from '@/lib/http';import {dashboardFilters,dashboardKinds} from '@/lib/dashboard';
export async function GET(request:Request){
 const {client,user}=await verifiedSession();if(!client||!user)return NextResponse.json({error:'Sign in with a verified account.'},{status:401});
 const q=new URL(request.url).searchParams,p=dashboardFilters.safeParse({org:q.get('org'),branch:q.get('branch')||undefined,from:q.get('from'),until:q.get('until'),branchPage:q.get('branchPage')||1});
 if(!p.success)return NextResponse.json({error:'Choose valid dashboard filters and a range up to 366 days.'},{status:400});
 const f=p.data,kind=q.get('kind');let r;
 if(kind){const k=z.enum(dashboardKinds).safeParse(kind),page=z.coerce.number().int().min(1).max(100000).safeParse(q.get('page')||1);if(!k.success||!page.success)return NextResponse.json({error:'Check dashboard record filters.'},{status:400});r=await client.rpc('owner_dashboard_records',{org:f.org,branch:f.branch||null,first_day:f.from,last_day:f.until,record_kind:k.data,page_number:page.data})}
 else r=await client.rpc('owner_dashboard',{org:f.org,branch:f.branch||null,first_day:f.from,last_day:f.until,branch_page:f.branchPage});
 if(r.error)return databaseError(r.error);return NextResponse.json(r.data,{headers:{'Cache-Control':'private, no-store'}});
}
