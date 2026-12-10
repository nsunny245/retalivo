import {z} from 'zod';
const localTime=z.string().regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/).refine(v=>!Number.isNaN(Date.parse(v+'Z'))&&new Date(v+'Z').toISOString().slice(0,16)===v);
const reason=z.string().trim().min(5).max(500);
const correction=z.object({action:z.literal('submit'),kind:z.literal('correction'),organizationId:z.uuid(),branchId:z.uuid(),employeeId:z.uuid(),targetRecordId:z.uuid().nullable(),voidRecord:z.boolean(),localIn:localTime.nullable(),localOut:localTime.nullable(),clientKey:z.uuid(),reason}).strict().refine(i=>i.voidRecord?!!i.targetRecordId&&i.localIn===null&&i.localOut===null:!!i.localIn&&!!i.localOut&&i.localOut>i.localIn);
const leave=z.object({action:z.literal('submit'),kind:z.literal('leave'),organizationId:z.uuid(),branchId:z.uuid(),employeeId:z.uuid(),firstDay:z.iso.date(),lastDay:z.iso.date(),category:z.enum(['annual','sick','personal','other']),clientKey:z.uuid(),reason}).strict().refine(i=>i.lastDay>=i.firstDay);
export const attendanceRequestInput=z.union([
 correction,leave,
 z.object({action:z.literal('decide'),requestId:z.uuid(),decision:z.enum(['approved','rejected','withdrawn']),reason}).strict(),
 z.object({action:z.literal('cancel-leave'),requestId:z.uuid(),reason}).strict(),
 z.object({action:z.literal('link'),organizationId:z.uuid(),employeeId:z.uuid(),userId:z.uuid().nullable(),reason}).strict(),
 z.object({action:z.literal('approver'),organizationId:z.uuid(),branchId:z.uuid(),userId:z.uuid(),enabled:z.boolean(),reason}).strict(),
]);
export type EffectiveAttendance={record_id:string;employee_id:string;employee_code:string;employee_name:string;raw_session_id:string|null;revision:number;check_in_at:string|null;check_out_at:string|null;voided:boolean;shift_snapshot:{shiftDate?:string}|null};
export type RequestAccess={manage:boolean;approve:boolean;operational:boolean;self:{id:string;name:string;code:string;branchId:string;status:string}|null};
export type AttendanceRequest={id:string;employee_id:string;employee_code:string;employee_name:string;request_kind:'correction'|'leave';record_id:string|null;raw_session_id:string|null;base_revision:number;original_in:string|null;original_out:string|null;original_voided:boolean;proposed_in:string|null;proposed_out:string|null;void_record:boolean;leave_from:string|null;leave_until:string|null;leave_type:string|null;timezone:string;reason:string;requested_by:string;created_at:string;status:string;decided_by:string|null;decided_at:string|null;decision_reason:string|null};
export type TeamAccount={user_id:string;email:string;role:string;employee_id:string|null;approval_enabled:boolean};
export type LeaveCancellation={request_id:string;reason:string;cancelled_at:string};
export function localInputValue(value:string|null,timezone:string){if(!value)return '';const parts=new Intl.DateTimeFormat('en',{timeZone:timezone,year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).formatToParts(new Date(value));const get=(type:string)=>parts.find(p=>p.type===type)!.value;return `${get('year')}-${get('month')}-${get('day')}T${get('hour')}:${get('minute')}`;}
