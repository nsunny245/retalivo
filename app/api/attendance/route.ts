import {cookies} from 'next/headers';
import {NextResponse} from 'next/server';
import {authenticatedRequest,smallJson,databaseError} from '@/lib/http';
import {attendanceInput,KIOSK_COOKIE,kioskCookieOptions} from '@/lib/attendance';
export async function POST(request:Request){
 const session=await authenticatedRequest(request);if(session.error)return session.error;
 let parsed;try{parsed=attendanceInput.safeParse(await smallJson(request));}catch{return NextResponse.json({error:'Invalid request.'},{status:400});}
 if(!parsed.success)return NextResponse.json({error:'Check the attendance details. PINs must contain 6–12 digits; changes need a reason.'},{status:400});
 const i=parsed.data;
 if(i.action==='register'){
  const {data,error}=await session.client.rpc('register_attendance_kiosk',{org:i.organizationId,branch:i.branchId,device_name:i.name});
  if(error)return databaseError(error);
  // Remove dashboard credentials before returning the browser to a shared kiosk.
  const signedOut=await session.client.auth.signOut({scope:'local'});
  if(signedOut.error){await session.client.rpc('revoke_attendance_kiosk',{kiosk:data.id});return NextResponse.json({error:'Unable to sign out securely. Kiosk was not opened.'},{status:503});}
  (await cookies()).set(KIOSK_COOKIE,data.token,{...kioskCookieOptions,maxAge:12*60*60});
  return NextResponse.json({ok:true,redirect:'/kiosk'},{headers:{'Cache-Control':'private, no-store'}});
 }
 const result=i.action==='pin'?await session.client.rpc('set_attendance_pin',{org:i.organizationId,employee:i.employeeId,new_pin:i.pin,reason:i.reason})
 :i.action==='revoke'?await session.client.rpc('revoke_attendance_kiosk',{kiosk:i.kioskId})
 :await session.client.rpc('record_manual_attendance',{org:i.organizationId,branch:i.branchId,employee:i.employeeId,event_kind:i.kind,request:i.requestId,reason:i.reason});
 if(result.error)return databaseError(result.error);
 if(i.action==='manual'&&!result.data?.ok)return NextResponse.json({error:result.data?.error||'Unable to record attendance.'},{status:409,headers:{'Cache-Control':'private, no-store'}});
 return NextResponse.json(result.data||{ok:true},{headers:{'Cache-Control':'private, no-store'}});
}
