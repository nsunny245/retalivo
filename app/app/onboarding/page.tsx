import Link from 'next/link';
import { redirect } from 'next/navigation';
import { verifiedSession } from '@/lib/supabase/server';
import { OnboardingForm } from '@/components/onboarding-form';
export default async function Page() {
  const { client, user } = await verifiedSession();
  if (!client || !user) redirect('/sign-in');
  const { data, error } = await client.from('memberships').select('organization_id').eq('user_id', user.id).limit(1);
  if (error) throw Error('Unable to check your membership. Please try again.');
  if (data?.length) redirect('/app');
  return <><nav className="container info-note"><Link href="/app/invitations">Invited by a shop owner? View your invitations →</Link></nav><OnboardingForm email={user.email || ''}/></>;
}
