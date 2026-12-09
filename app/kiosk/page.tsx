import {cookies} from 'next/headers';
import {kioskClient} from '@/lib/supabase/kiosk';
import {KIOSK_COOKIE,type KioskContext} from '@/lib/attendance';
import {KioskForm} from '@/components/kiosk-form';
export const dynamic='force-dynamic';
export const metadata={title:'Attendance kiosk',robots:{index:false,follow:false}};
export default async function Page(){
 const token=(await cookies()).get(KIOSK_COOKIE)?.value;let context:KioskContext|null=null;
 if(token){const client=kioskClient();if(client){const {data,error}=await client.rpc('attendance_kiosk_context',{device_token:token});if(error)throw Error('Unable to check kiosk access. Try again.');context=data;}}
 return <KioskForm context={context}/>;
}
