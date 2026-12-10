import Link from 'next/link';
import {notFound,redirect} from 'next/navigation';
import {verifiedSession} from '@/lib/supabase/server';
import {AttendanceRequests} from '@/components/attendance-requests';
import type {AttendanceStaff} from '@/lib/attendance';
import type {RequestAccess,AttendanceRequest,EffectiveAttendance,TeamAccount,LeaveCancellation} from '@/lib/attendance-requests';
export default async function Page({searchParams}:{searchParams:Promise<{org?:string;branch?:string}>}){
 const {client,user}=await verifiedSession();if(!client||!user)redirect('/sign-in');const params=await searchParams;
 const memberships=await client.from('memberships').select('organization_id,role').eq('user_id',user.id).order('organization_id');if(memberships.error)throw Error('Unable to check your organization access.');
 const membership=params.org?memberships.data?.find(m=>m.organization_id===params.org):memberships.data?.[0];if(!membership)redirect('/app/onboarding');const org=membership.organization_id,owner=membership.role==='owner',manager=['owner','manager'].includes(membership.role);
 const [organization,branches,selfResult]=await Promise.all([client.from('organizations').select('name,timezone').eq('id',org).single(),client.from('branches').select('id,name,archived_at').eq('organization_id',org).order('name'),client.rpc('attendance_self',{org})]);
 if(organization.error||branches.error||selfResult.error)throw Error('Unable to load request access.');
 const self=selfResult.data as RequestAccess['self'];
 if(!manager&&!self)return <main id="main" className="container live-body"><Link href={`/app?org=${org}`}>← Organization overview</Link><h1>Corrections & leave</h1><p>Ask your owner to link this verified team account to your employee record. You can then request corrections and leave for yourself.</p></main>;
 const branch=params.branch?branches.data?.find(b=>b.id===params.branch):manager?branches.data?.find(b=>!b.archived_at)||branches.data?.[0]:branches.data?.find(b=>b.id===self?.branchId);
 if(params.branch&&!branch)notFound();if(branch&&!manager&&branch.id!==self?.branchId)notFound();
 if(!branch)return <main id="main" className="container live-body"><Link href={`/app?org=${org}`}>← Organization overview</Link><h1>Corrections & leave</h1><p>No branch is assigned to your account. Ask your owner to update your access.</p></main>;
 const [accessResult,recordsResult,requestsResult,cancellationsResult,staffResult,accountsResult]=await Promise.all([
 client.rpc('attendance_request_access',{org,branch:branch.id}),client.rpc('attendance_request_records',{org,branch:branch.id}),
 client.from('attendance_requests').select('id,employee_id,employee_code,employee_name,request_kind,record_id,raw_session_id,base_revision,original_in,original_out,original_voided,proposed_in,proposed_out,void_record,leave_from,leave_until,leave_type,timezone,reason,requested_by,created_at,status,decided_by,decided_at,decision_reason').eq('organization_id',org).eq('branch_id',branch.id).order('created_at',{ascending:false}).limit(200),
 client.from('attendance_leave_cancellations').select('request_id,reason,cancelled_at').eq('organization_id',org).eq('branch_id',branch.id).order('cancelled_at',{ascending:false}).limit(200),
 manager?client.rpc('attendance_staff',{org,branch:branch.id}):Promise.resolve({data:[],error:null}),
 owner?client.rpc('attendance_team_accounts',{org,branch:branch.id}):Promise.resolve({data:[],error:null}),
 ]);
 if([accessResult,recordsResult,requestsResult,cancellationsResult,staffResult,accountsResult].some(r=>r.error))throw Error('Unable to load correction and leave requests.');
 const access=accessResult.data as RequestAccess;
 return <main id="main" className="container live-body"><nav className="organization-tabs" aria-label="Organization navigation"><Link href={`/app?org=${org}`}>← Organization overview</Link>{manager&&<><Link href={`/app/attendance?org=${org}&branch=${branch.id}`}>Raw attendance</Link><Link href={`/app/reports?org=${org}&branch=${branch.id}`}>Reports</Link><Link href={`/app/shifts?org=${org}&branch=${branch.id}`}>Approved shift review</Link></>}</nav><div className="live-heading"><div><span className="eyebrow">CORRECTIONS & LEAVE · {organization.data!.name}</span><h1>Clear requests. A retained history.</h1><p>{branch.name} · {organization.data!.timezone}</p></div></div>{manager&&<nav className="organization-tabs" aria-label="Request branch">{branches.data?.map(b=><Link key={b.id} aria-current={b.id===branch.id?'page':undefined} href={`/app/requests?org=${org}&branch=${b.id}`}>{b.name}{b.archived_at?' · archived':''}</Link>)}</nav>}<div className="activation-banner"><div><strong>{access.operational?access.approve?'You can review requests at this branch':'Submit requests for review':'Read access · subscription needs attention'}</strong><p>Original events stay unchanged. Approvals update the effective attendance review. Leave is full-day; paid entitlement and payroll are not calculated. Offline staff can ask a manager to record a request.</p></div></div><AttendanceRequests organizationId={org} branchId={branch.id} timezone={organization.data!.timezone} access={access} owner={owner} userId={user.id} staff={(staffResult.data||[]) as AttendanceStaff[]} records={(recordsResult.data||[]) as EffectiveAttendance[]} requests={(requestsResult.data||[]) as AttendanceRequest[]} accounts={(accountsResult.data||[]) as TeamAccount[]} cancellations={(cancellationsResult.data||[]) as LeaveCancellation[]}/></main>;
}
