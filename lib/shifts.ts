import {z} from 'zod';
const minute=z.number().int().min(0).max(1439);
const create=z.object({action:z.literal('create'),organizationId:z.uuid(),branchId:z.uuid(),name:z.string().trim().min(2).max(80),start:minute,end:minute,restDays:z.array(z.number().int().min(1).max(7)).max(6).refine(a=>new Set(a).size===a.length),grace:z.number().int().min(0).max(180),cutoff:z.number().int().min(0).max(1440),early:z.number().int().min(0).max(180),breakStart:minute.nullable(),breakEnd:minute.nullable(),breakPaid:z.boolean()}).strict().refine(i=>{
 if(i.start===i.end)return false;
 if(i.breakStart===null||i.breakEnd===null)return i.breakStart===i.breakEnd;
 return i.breakStart!==i.breakEnd&&((i.breakStart-i.start+1440)%1440)+((i.breakEnd-i.breakStart+1440)%1440)<=((i.end-i.start+1440)%1440);
},{message:'Breaks must fall within the shift; start and end must differ.'});
export const shiftInput=z.discriminatedUnion('action',[
 create,
 z.object({action:z.literal('assign'),organizationId:z.uuid(),branchId:z.uuid(),employeeId:z.uuid(),templateId:z.uuid(),startDate:z.iso.date(),endDate:z.iso.date().nullable(),reason:z.string().trim().min(5).max(300)}).strict().refine(i=>!i.endDate||i.endDate>=i.startDate),
 z.object({action:z.literal('end'),organizationId:z.uuid(),branchId:z.uuid(),employeeId:z.uuid(),lastDay:z.iso.date(),reason:z.string().trim().min(5).max(300)}).strict(),
 z.object({action:z.literal('archive'),templateId:z.uuid(),reason:z.string().trim().min(5).max(300)}).strict(),
]);
export function minuteOfDay(value:string){if(!/^([01]\d|2[0-3]):[0-5]\d$/.test(value))return NaN;const [h,m]=value.split(':').map(Number);return h*60+m;}
export function clockLabel(minute:number){return `${String(Math.floor(minute/60)).padStart(2,'0')}:${String(minute%60).padStart(2,'0')}`;}
export function dayInZone(value:Date,zone:string){const p=new Intl.DateTimeFormat('en',{timeZone:zone,year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(value);return ['year','month','day'].map(k=>p.find(v=>v.type===k)!.value).join('-');}
export function nextDay(day:string){const d=new Date(`${day}T12:00:00Z`);d.setUTCDate(d.getUTCDate()+1);return d.toISOString().slice(0,10);}
export const weekDays=[['Mon',1],['Tue',2],['Wed',3],['Thu',4],['Fri',5],['Sat',6],['Sun',7]] as const;
export const shiftStates:Record<string,string>={approved_leave:'Approved leave',leave_conflict:'Leave / attendance conflict',rest_day:'Rest day',timezone_review:'Timezone needs review',unmatched:'Unmatched attendance',upcoming:'Upcoming',pending:'Awaiting cutoff',absent:'Absent',missing_checkout:'Missing checkout',checked_in:'Checked in',late:'Late',present:'Present'};
export type ShiftTemplate={id:string;name:string;timezone:string;start_minute:number;end_minute:number;rest_days:number[];grace_minutes:number;cutoff_minutes:number;early_minutes:number;break_start:number|null;break_end:number|null;break_paid:boolean;archived_at:string|null};
export type ShiftAssignment={id:string;employee_id:string;employee_code:string;employee_name:string;template_id:string;effective_from:string;effective_until:string|null;cancelled_at:string|null};
export type ShiftRow={assignmentId:string;employeeId:string;employeeCode:string;employeeName:string;shiftName:string;shiftDate:string;timezone:string;startAt:string;endAt:string;cutoffAt:string;status:string;lateMinutes:number;scheduledMinutes:number;recordedMinutes:number|null;overtimeMinutes:number|null;sessionCount:number;openSessions:number;breakPaid:boolean;breakStartAt:string|null;breakEndAt:string|null};
export type ShiftDay={day:string;timezone:string;asOf:string;rows:ShiftRow[];unscheduled:{sessionId:string;employeeName:string;employeeCode:string;checkInAt:string;checkOutAt:string|null}[]};
