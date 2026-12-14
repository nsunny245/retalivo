import {NextResponse} from 'next/server';
import {authenticatedRequest,databaseError,smallJson} from '@/lib/http';
import {financeInput} from '@/lib/finance';
export async function POST(request:Request){
 const s=await authenticatedRequest(request);if(s.error)return s.error;
 let p;try{p=financeInput.safeParse(await smallJson(request))}catch{return NextResponse.json({error:'Invalid finance request.'},{status:400})}
 if(!p.success)return NextResponse.json({error:'Check expense, count, amount, date and reason.'},{status:400});
 const v=p.data;
 const r=v.operation==='expense'?await s.client.rpc('post_branch_expense',{org:v.organizationId,branch:v.branchId,request_id:v.id,category:v.category,business_date:v.date,amount:v.amountPaisa,payment_method:v.method,reference:v.reference,post_reason:v.reason,reversal_of:v.reversalOf}):await s.client.rpc('record_cash_count',{org:v.organizationId,branch:v.branchId,request_id:v.id,day:v.date,opening:v.openingPaisa,counted:v.countedPaisa,expected_revision:v.revision,post_reason:v.reason});
 if(r.error){const e=databaseError(r.error);return NextResponse.json({...await e.json(),errorCode:r.error.code},{status:e.status})}
 return NextResponse.json({ok:true,...r.data},{headers:{'Cache-Control':'private, no-store'}});
}
