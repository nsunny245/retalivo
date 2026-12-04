import Link from 'next/link';
import { redirect,notFound } from 'next/navigation';
import { verifiedSession } from '@/lib/supabase/server';
import { canOperate } from '@/lib/access';
import { InviteStaff,InvitationAction } from '@/components/staff-invitations';
export default async function Page({searchParams}:{searchParams:Promise<{org?:string}>}) {
 const {client,user}=await verifiedSession();if(!client||!user)redirect('/sign-in');
 const {org}=await searchParams;if(!org||!/^[0-9a-f-]{36}$/i.test(org))notFound();
 const {data:membership,error:membershipError}=await client.from('memberships').select('role').eq('organization_id',org).eq('user_id',user.id).maybeSingle();
 if(membershipError)throw Error('Unable to check your access.');if(membership?.role!=='owner')notFound();
 const [organization,subscription,branches,invitations,members]=await Promise.all([
 client.from('organizations').select('name,status').eq('id',org).single(),
 client.from('subscriptions').select('state,expires_at,staff_limit').eq('organization_id',org).single(),
 client.from('branches').select('id,name,archived_at').eq('organization_id',org).order('name'),
 client.from('staff_invitations').select('id,email,role,branch_id,expires_at,accepted_at,revoked_at').eq('organization_id',org).order('created_at',{ascending:false}).limit(100),
 client.from('memberships').select('user_id,role').eq('organization_id',org),
 ]);
 if([organization,subscription,branches,invitations,members].some(r=>r.error))throw Error('Unable to load team access.');
 const writable=canOperate(organization.data!.status,subscription.data!.state,subscription.data!.expires_at);
 return <main id="main" className="container live-body"><Link href={`/app?org=${org}`}>← Organization overview</Link><div className="live-heading"><div><span className="eyebrow">TEAM ACCESS</span><h1>Your people, the right access.</h1><p>{organization.data!.name} · {members.data?.filter(m=>m.role!=='owner').length} of {subscription.data!.staff_limit} staff joined</p></div></div>
 <div className="activation-banner"><div><strong>Invitations are shared manually</strong><p>No invitation email is sent. Ask colleagues to register and verify the invited email, then open <Link href="/app/invitations">Invitations</Link>. Pending invitations reserve a staff slot for 7 days. Retail and attendance operations are still in development.</p></div></div>
 <div className="live-columns"><section className="panel"><div className="panel-heading"><h2>Invite a colleague</h2></div>{writable?<InviteStaff organizationId={org} branches={(branches.data||[]).filter(b=>!b.archived_at)}/>:<p className="info-note">Staff changes become available after subscription activation.</p>}</section>
 <section className="panel"><div className="panel-heading"><h2>Invitation history</h2></div>{!invitations.data?.length&&<p className="info-note">No invitations yet.</p>}{invitations.data?.map(i=>{const status=i.revoked_at?'Revoked':i.accepted_at?'Accepted':Date.parse(i.expires_at)<=Date.now()?'Expired':'Pending';return <article className="team-invitation" key={i.id}><h3>{i.email}</h3><p>{i.role} · {branches.data?.find(b=>b.id===i.branch_id)?.name||'Branch unavailable'} · {status}</p><p>Expires {new Date(i.expires_at).toISOString().slice(0,10)} (UTC)</p>{writable&&status==='Pending'&&<InvitationAction id={i.id} action="revoke"/>}</article>})}</section></div><p className="live-footnote">Owners manage this organization only. Staff cannot invite owners, view billing or access cost and profit fields. Only assigned branches are visible.</p></main>;
}
