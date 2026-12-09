import { NextResponse } from 'next/server';
import { authenticatedRequest,smallJson,databaseError } from '@/lib/http';
import { employeeInput,salaryPaisa } from '@/lib/employees';
export async function POST(request:Request) {
 const session=await authenticatedRequest(request);if(session.error)return session.error;
 let parsed;try{parsed=employeeInput.safeParse(await smallJson(request));}catch{return NextResponse.json({error:'Invalid request.'},{status:400});}
 if(!parsed.success)return NextResponse.json({error:'Check the employee details. Updates need a reason; salary must have at most two decimal places.'},{status:400});
 const i=parsed.data;
 const {data,error}=await session.client.rpc('save_employee',{org:i.organizationId,employee:i.employeeId,expected_version:i.expectedVersion,code:i.code,full_name:i.name,contact_details:i.contact,staff_role:i.role,branch:i.branchId,joined:i.joinDate,employee_status:i.status,salary_paisa:salaryPaisa(i.salary),change_reason:i.reason});
 if(error)return databaseError(error);
 return NextResponse.json({employeeId:data});
}
