import {NextResponse} from 'next/server';
import {authenticatedRequest,smallJson,databaseError} from '@/lib/http';
import {attendanceRequestInput} from '@/lib/attendance-requests';
export async function POST(request:Request){
 const session=await authenticatedRequest(request);if(session.error)return session.error;
 let parsed;try{parsed=attendanceRequestInput.safeParse(await smallJson(request));}catch{return NextResponse.json({error:'Invalid request.'},{status:400});}
 if(!parsed.success)return NextResponse.json({error:'Check the request dates, times and reason (5–500 characters).'},{status:400});
 const i=parsed.data;
 const result=i.action==='submit'?await session.client.rpc('submit_attendance_request',{org:i.organizationId,branch:i.branchId,employee:i.employeeId,kind:i.kind,target_record:i.kind==='correction'?i.targetRecordId:null,is_void:i.kind==='correction'?i.voidRecord:false,local_in:i.kind==='correction'?i.localIn:null,local_out:i.kind==='correction'?i.localOut:null,first_day:i.kind==='leave'?i.firstDay:null,last_day:i.kind==='leave'?i.lastDay:null,category:i.kind==='leave'?i.category:null,client_request:i.clientKey,request_reason:i.reason})
 :i.action==='decide'?await session.client.rpc('decide_attendance_request',{request:i.requestId,decision:i.decision,decision_reason:i.reason})
 :i.action==='cancel-leave'?await session.client.rpc('cancel_approved_leave',{request:i.requestId,cancel_reason:i.reason})
 :i.action==='link'?await session.client.rpc('link_attendance_employee',{org:i.organizationId,employee:i.employeeId,account_user:i.userId,reason:i.reason})
 :await session.client.rpc('set_attendance_approver',{org:i.organizationId,branch:i.branchId,manager:i.userId,enabled:i.enabled,reason:i.reason});
 if(result.error)return databaseError(result.error);
 return NextResponse.json({ok:true,requestId:i.action==='submit'?result.data:undefined},{headers:{'Cache-Control':'private, no-store'}});
}
