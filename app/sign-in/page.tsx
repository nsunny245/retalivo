import { AccountForm } from '@/components/account-form';
export const metadata = { title: 'Sign in', robots: { index: false, follow: false } };
export default async function Page({ searchParams }: { searchParams: Promise<{ notice?: string }> }) {
  const { notice } = await searchParams;
  return <AccountForm mode="signin" notice={notice === 'link-expired' ? 'This link could not be verified. It may have expired or been opened in another browser. Request a fresh email and open it in the same browser.' : ''}/>;
}
