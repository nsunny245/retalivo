import {cookies} from 'next/headers';
import {NextResponse} from 'next/server';
import {sameOrigin} from '@/lib/access';
import {smallJson} from '@/lib/http';
import {kioskClient} from '@/lib/supabase/kiosk';
import {kioskInput,KIOSK_COOKIE,kioskCookieOptions} from '@/lib/attendance';
const headers={'Cache-Control':'private, no-store'};
export async function POST(request:Request){
 if(!sameOrigin(request.headers.get('origin'),process.env.NEXT_PUBLIC_SITE_URL||request.url))return NextResponse.json({error:'Invalid request origin.'},{status:403,headers});
 const token=(await cookies()).get(KIOSK_COOKIE)?.value;if(!token)return NextResponse.json({error:'Kiosk authorization required.'},{status:401,headers});
 const client=kioskClient();if(!client)return NextResponse.json({error:'Attendance is not configured.'},{status:503,headers});
 let parsed;try{parsed=kioskInput.safeParse(await smallJson(request));}catch{return NextResponse.json({error:'Invalid request.'},{status:400,headers});}
 if(!parsed.success)return NextResponse.json({error:'Check your employee ID and 6–12 digit PIN.'},{status:400,headers});
 const i=parsed.data;
 const {data,error}=await client.rpc('record_kiosk_attendance',{device_token:token,employee_code:i.employeeCode,pin:i.pin,event_kind:i.kind,request:i.requestId});
 if(error)return NextResponse.json({error:'Attendance is unavailable. Retry the same request.'},{status:503,headers});
 return NextResponse.json(data?.ok?data:{error:data?.error||'Unable to record attendance.'},{status:data?.ok?200:data?.limited?429:400,headers});
}
export async function DELETE(request:Request){
 if(!sameOrigin(request.headers.get('origin'),process.env.NEXT_PUBLIC_SITE_URL||request.url))return NextResponse.json({error:'Invalid request origin.'},{status:403,headers});
 const store=await cookies(),token=store.get(KIOSK_COOKIE)?.value;
 if(token){const client=kioskClient();if(!client)return NextResponse.json({error:'Unable to end kiosk. Try again.'},{status:503,headers});const {error}=await client.rpc('end_attendance_kiosk',{device_token:token});if(error)return NextResponse.json({error:'Unable to end kiosk. Try again.'},{status:503,headers});}
 store.set(KIOSK_COOKIE,'',{...kioskCookieOptions,maxAge:0});return NextResponse.json({ok:true},{headers});
}
