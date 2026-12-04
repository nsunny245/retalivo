import Link from 'next/link';
import { redirect } from 'next/navigation';
import { verifiedSession } from '@/lib/supabase/server';
import { InvitationAction } from '@/components/staff-invitations';
export default async function Page() {
 const {client,user}=await verifiedSession();if(!client||!user)redirect('/sign-in');
 const {data,error}=await client.rpc('pending_staff_invitations');if(error)throw Error('Unable to load your invitations.');
 const invitations=(data||[]) as {id:string;organization_name:string;role:string;branch_name:string;expires_at:string}[];
 return <main id="main" className="container live-body"><Link href="/app">← Your workspace</Link><div className="live-heading"><div><span className="eyebrow">INVITATIONS</span><h1>Join your shop’s team.</h1><p>Only invitations for your verified email are shown.</p></div></div><section className="panel">{!invitations.length&&<p className="info-note">No pending invitations. Ask your owner to invite the email used for this account.</p>}{invitations.map(i=><article className="team-invitation" key={i.id}><h2>{i.organization_name}</h2><p>{i.role} · {i.branch_name}</p><p>Expires {new Date(i.expires_at).toISOString().slice(0,10)} (UTC). Accepting gives you this role and branch access.</p><InvitationAction id={i.id} action="accept"/></article>)}</section></main>;
}
