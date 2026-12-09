import { z } from 'zod';
export const employeeInput = z.object({
 organizationId:z.uuid(), employeeId:z.uuid().nullable(), expectedVersion:z.iso.datetime({offset:true}).nullable(),
 code:z.string().trim().toUpperCase().regex(/^[A-Z0-9][A-Z0-9_-]{1,29}$/),
 name:z.string().trim().min(2).max(120),contact:z.string().trim().max(200),
 role:z.enum(['manager','cashier','employee']),branchId:z.uuid(),joinDate:z.iso.date(),
 status:z.enum(['active','inactive']),salary:z.string().regex(/^(?:\d{1,9}(?:\.\d{1,2})?)?$/),
 reason:z.string().trim().max(300),
}).strict().refine(input=>!input.employeeId||input.reason.length>=5,{message:'A change reason is required.'});
// Decimal parsing without floating-point currency multiplication.
export function salaryPaisa(value:string):number|null {
 if(!value)return null;
 const [whole,fraction='']=value.split('.');return Number(whole)*100+Number(fraction.padEnd(2,'0'));
}
export type EmployeeRecord={id:string;employee_code:string;name:string;contact:string;role:string;branch_id:string;join_date:string;status:string;updated_at:string;salary:number|null};
export type EmployeeBranch={id:string;name:string;archived_at:string|null};
