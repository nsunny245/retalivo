import Link from 'next/link';
import {redirect,notFound} from 'next/navigation';
import {verifiedSession} from '@/lib/supabase/server';
import {AttendanceControls} from '@/components/attendance-controls';
import {attendanceTime,type AttendanceStaff,type AttendanceKiosk,type AttendanceEvent,type AttendanceSession} from '@/lib/attendance';
export default async function Page({searchParams}:{searchParams:Promise<{org?:string;branch?:string}>}){
 const {client,user}=await verifiedSession();if(!client||!user)redirect('/sign-in');const params=await searchParams;
 const {data:memberships,error}=await client.from('memberships').select('organization_id,role').eq('user_id',user.id).order('organization_id');if(error)throw Error('Unable to check attendance access.');
 const membership=params.org?memberships?.find(m=>m.organization_id===params.org):memberships?.find(m=>['owner','manager'].includes(m.role));
 if(!membership||!['owner','manager'].includes(membership.role))notFound();const org=membership.organization_id,owner=membership.role==='owner';
 const [organization,branches]=await Promise.all([client.from('organizations').select('name,timezone').eq('id',org).single(),client.from('branches').select('id,name,archived_at').eq('organization_id',org).order('name')]);
 if(organization.error||branches.error)throw Error('Unable to load attendance branches.');
 const branch=params.branch?branches.data?.find(b=>b.id===params.branch):branches.data?.find(b=>!b.archived_at)||branches.data?.[0];
 if(params.branch&&!branch)notFound();
 if(!branch)return <main id="main" className="container live-body"><Link href={`/app?org=${org}`}>← Organization overview</Link><h1>Attendance</h1><p>No branches are assigned to your account.</p></main>;
 const [staffResult,kiosksResult,operational,eventsResult,sessionsResult]=await Promise.all([
 client.rpc('attendance_staff',{org,branch:branch.id}),client.rpc('attendance_kiosks',{org,branch:branch.id}),client.rpc('attendance_operational',{org,branch:branch.id}),
 client.from('attendance_events').select('id,employee_id,employee_code,employee_name,kind,source,reason,occurred_at').eq('organization_id',org).eq('branch_id',branch.id).order('occurred_at',{ascending:false}).limit(100),
 client.from('attendance_sessions').select('id,employee_id,check_in_at,check_out_at').eq('organization_id',org).eq('branch_id',branch.id).is('check_out_at',null).order('check_in_at'),
 ]);
 if([staffResult,kiosksResult,operational,eventsResult,sessionsResult].some(r=>r.error))throw Error('Unable to load attendance.');
 const staff=(staffResult.data||[]) as AttendanceStaff[],kiosks=(kiosksResult.data||[]) as AttendanceKiosk[],events=(eventsResult.data||[]) as AttendanceEvent[],sessions=(sessionsResult.data||[]) as AttendanceSession[],timezone=organization.data!.timezone;
 return <main id="main" className="container live-body"><nav className="organization-tabs" aria-label="Organization navigation"><Link href={`/app?org=${org}`}>← Organization overview</Link>{owner&&<Link href={`/app/employees?org=${org}`}>Employee records</Link>}<Link href="/kiosk">This device’s kiosk</Link></nav><div className="live-heading"><div><span className="eyebrow">ATTENDANCE · {organization.data!.name}</span><h1>Every arrival, recorded.</h1><p>{branch.name} · {timezone} · {sessions.length} open sessions</p></div></div><nav className="organization-tabs" aria-label="Attendance branch">{branches.data?.map(b=><Link aria-current={b.id===branch.id?'page':undefined} key={b.id} href={`/app/attendance?org=${org}&branch=${b.id}`}>{b.name}{b.archived_at?' · archived':''}</Link>)}</nav><div className="activation-banner"><div><strong>{operational.data?'Live attendance capture':'Read access · branch or subscription needs attention'}</strong><p>PIN kiosks and supervised entries use server time. Raw events are retained. Shifts, corrections, leave and monthly reports are separate upcoming tasks. Kiosks can be revoked even when operational access is paused.</p></div></div>
 <section className="panel attendance-open"><div className="panel-heading"><h2>Currently checked in</h2><span className="badge">{sessions.length}</span></div>{!sessions.length&&<p className="info-note">No open attendance sessions at this branch.</p>}{sessions.map(s=><article className="attendance-row" key={s.id}><strong>{staff.find(e=>e.id===s.employee_id)?.name||'Retained employee record'}</strong><p>Checked in {attendanceTime(s.check_in_at,timezone)}</p><span className="badge green">Open · no checkout inferred</span></article>)}</section>
 <AttendanceControls key={branch.id} organizationId={org} branchId={branch.id} staff={staff} owner={owner} writable={!!operational.data} kiosks={kiosks} timezone={timezone}/>
 <section className="panel attendance-history"><div className="panel-heading"><div><h2>Recent raw events</h2><p>Latest 100 entries at this branch, newest first. Times shown in {timezone}.</p></div></div>{!events.length&&<p className="info-note">No entries have been recorded.</p>}{events.map(e=><article className="attendance-row" key={e.id}><div><strong>{e.employee_name} · {e.employee_code}</strong><p>{e.kind==='check_in'?'Check in':'Check out'} · {e.source==='manual'?'Supervised manual entry':'PIN kiosk'} · {attendanceTime(e.occurred_at,timezone)}</p>{e.reason&&<p>Reason: {e.reason}</p>}</div><span className="badge">{e.source}</span></article>)}</section></main>;
}
