import { AccountForm } from '@/components/account-form';
export const metadata = { title: 'Create an owner account', robots: { index: false, follow: false } };
export default function Page() { return <AccountForm mode="signup"/>; }
