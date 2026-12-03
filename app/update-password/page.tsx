export const dynamic = 'force-dynamic';
import { redirect } from 'next/navigation';
import { verifiedSession } from '@/lib/supabase/server';
import { AccountForm } from '@/components/account-form';
export const metadata = { title: 'Set a new password', robots: { index: false, follow: false } };
export default async function Page() {
  const { user } = await verifiedSession();
  if (!user) redirect('/forgot-password');
  return <AccountForm mode="password"/>;
}
