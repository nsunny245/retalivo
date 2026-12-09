import {NextResponse} from 'next/server';
import {authenticatedRequest,smallJson,databaseError} from '@/lib/http';
import {shiftInput} from '@/lib/shifts';
export async function POST(request:Request){
 const session=await authenticatedRequest(request);if(session.error)return session.error;
 let parsed;try{parsed=shiftInput.safeParse(await smallJson(request));}catch{return NextResponse.json({error:'Invalid request.'},{status:400});}
 if(!parsed.success)return NextResponse.json({error:'Check the shift times, break, rest days, effective dates and reason.'},{status:400});
 const i=parsed.data;
 const result=i.action==='create'?await session.client.rpc('create_shift_template',{org:i.organizationId,branch:i.branchId,shift_name:i.name,starts:i.start,ends:i.end,rest:i.restDays,grace:i.grace,cutoff:i.cutoff,early:i.early,break_from:i.breakStart,break_to:i.breakEnd,paid_break:i.breakPaid})
 :i.action==='assign'?await session.client.rpc('assign_employee_shift',{org:i.organizationId,branch:i.branchId,employee:i.employeeId,template:i.templateId,starts_on:i.startDate,ends_on:i.endDate,reason:i.reason})
 :i.action==='end'?await session.client.rpc('end_employee_shift',{org:i.organizationId,branch:i.branchId,employee:i.employeeId,last_day:i.lastDay,reason:i.reason})
 :await session.client.rpc('archive_shift_template',{template:i.templateId,reason:i.reason});
 if(result.error)return databaseError(result.error);
 return NextResponse.json({ok:true},{headers:{'Cache-Control':'private, no-store'}});
}
