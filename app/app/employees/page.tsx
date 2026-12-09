import Link from 'next/link';
import {redirect,notFound} from 'next/navigation';
import {verifiedSession} from '@/lib/supabase/server';
import {canOperate} from '@/lib/access';
import {EmployeeRecords} from '@/components/employee-records';
export default async function Page({searchParams}:{searchParams:Promise<{org?:string}>}) {
 const {client,user}=await verifiedSession();if(!client||!user)redirect('/sign-in');
 const {org}=await searchParams;if(!org||!/^[0-9a-f-]{36}$/i.test(org))notFound();
 const membership=await client.from('memberships').select('role').eq('organization_id',org).eq('user_id',user.id).maybeSingle();
 if(membership.error)throw Error('Unable to check your access.');if(membership.data?.role!=='owner')notFound();
 const [organization,subscription,branches,employees,salaries]=await Promise.all([
 client.from('organizations').select('name,status').eq('id',org).single(),
 client.from('subscriptions').select('state,expires_at,staff_limit').eq('organization_id',org).single(),
 client.from('branches').select('id,name,archived_at').eq('organization_id',org).order('name'),
 client.from('employees').select('id,employee_code,name,contact,role,branch_id,join_date,status,updated_at').eq('organization_id',org).order('name'),
 client.from('employee_salaries').select('employee_id,monthly_paisa').eq('organization_id',org),
 ]);
 if([organization,subscription,branches,employees,salaries].some(r=>r.error))throw Error('Unable to load employee records. Please try again.');
 const writable=canOperate(organization.data!.status,subscription.data!.state,subscription.data!.expires_at);
 const records=(employees.data||[]).map(e=>({...e,salary:salaries.data?.find(s=>s.employee_id===e.id)?.monthly_paisa??null}));
 return <main id="main" className="container live-body"><nav className="organization-tabs" aria-label="Organization navigation"><Link href={`/app?org=${org}`}>← Organization overview</Link><Link href={`/app/team?org=${org}`}>Manage team accounts</Link><Link href={`/app/attendance?org=${org}`}>Attendance & PIN setup</Link></nav><div className="live-heading"><div><span className="eyebrow">EMPLOYEE RECORDS</span><h1>A place for every person.</h1><p>{organization.data!.name} · {records.filter(e=>e.status==='active').length} of {subscription.data!.staff_limit} active employee records</p></div></div><div className="activation-banner"><div><strong>{writable?'Your employee records stay with your shop.':'Read access · activation required for changes'}</strong><p>Deactivate employees to retain their history. Salary is visible only to owners. Set employee PINs in Attendance. Changing a profile does not change login permissions.</p></div></div><EmployeeRecords organizationId={org} employees={records} branches={branches.data||[]} writable={writable}/></main>;
}
