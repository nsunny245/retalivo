import { AccountForm } from '@/components/account-form';
export const metadata = { title: 'Reset your password', robots: { index: false, follow: false } };
export default function Page() { return <AccountForm mode="recovery"/>; }
