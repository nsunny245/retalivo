import {z} from 'zod';
export const attendanceInput=z.discriminatedUnion('action',[
 z.object({action:z.literal('pin'),organizationId:z.uuid(),employeeId:z.uuid(),pin:z.string().regex(/^\d{6,12}$/).nullable(),reason:z.string().trim().min(5).max(300)}).strict(),
 z.object({action:z.literal('register'),organizationId:z.uuid(),branchId:z.uuid(),name:z.string().trim().min(2).max(80)}).strict(),
 z.object({action:z.literal('revoke'),kioskId:z.uuid()}).strict(),
 z.object({action:z.literal('manual'),organizationId:z.uuid(),branchId:z.uuid(),employeeId:z.uuid(),kind:z.enum(['check_in','check_out']),requestId:z.uuid(),reason:z.string().trim().min(5).max(300)}).strict(),
]);
export const kioskInput=z.object({employeeCode:z.string().trim().toUpperCase().regex(/^[A-Z0-9][A-Z0-9_-]{1,29}$/),pin:z.string().regex(/^\d{6,12}$/),kind:z.enum(['check_in','check_out']),requestId:z.uuid()}).strict();
export const KIOSK_COOKIE=process.env.NODE_ENV==='production'?'__Host-retalivo-kiosk':'retalivo_kiosk';
export const kioskCookieOptions={httpOnly:true,secure:process.env.NODE_ENV==='production',sameSite:'strict' as const,path:'/'};
export function attendanceTime(value:string,timezone:string) {
 return new Intl.DateTimeFormat('en-PK',{timeZone:timezone,dateStyle:'medium',timeStyle:'short'}).format(new Date(value));
}
export type AttendanceStaff={id:string;employee_code:string;name:string;status:string;pin_ready:boolean};
export type AttendanceEvent={id:string;employee_id:string;employee_code:string;employee_name:string;kind:string;source:string;reason:string|null;occurred_at:string};
export type AttendanceSession={id:string;employee_id:string;check_in_at:string;check_out_at:string|null};
export type AttendanceKiosk={id:string;name:string;expires_at:string;revoked_at:string|null};
export type KioskContext={organization:string;branch:string;device:string;timezone:string;expiresAt:string};
