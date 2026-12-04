'use client';
import { useState } from 'react';
import Link from 'next/link';
import { Brand } from './brand';
import { browserClient } from '@/lib/supabase/browser';
type Mode = 'signup' | 'signin' | 'recovery' | 'password';
const copy = {
  signup: ['Create your Retalivo account.', 'Verify your email, then join an invited team or set up your own organization.', 'Create account'],
  signin: ['Welcome back.', 'Sign in to your organization’s secure workspace.', 'Sign in'],
  recovery: ['Get back to your shop.', 'We’ll send a password reset link if this address has an account.', 'Send reset link'],
  password: ['Choose a new password.', 'Use a unique password with at least 12 characters.', 'Update password'],
};
export function AccountForm({ mode, notice = '' }: { mode: Mode; notice?: string }) {
  const [status, setStatus] = useState(notice);
  const [busy, setBusy] = useState(false);
  const [sent, setSent] = useState(false);
  const [email, setEmail] = useState('');
  const [title, description, action] = copy[mode];
  async function submit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault(); setBusy(true); setStatus('');
    const form = event.currentTarget;
    const fields = new FormData(form);
    const address = String(fields.get('email') || email).trim();
    const password = String(fields.get('password') || '');
    try {
      const client = browserClient();
      if (mode === 'signup') {
        const { error } = await client.auth.signUp({ email: address, password, options: { emailRedirectTo: `${location.origin}/auth/callback`, data: { full_name: String(fields.get('name')).trim() } } });
        if (error) throw error;
        setEmail(address); setSent(true); form.reset();
        setStatus('Check your inbox for the verification link. If you already have an account, sign in or reset your password.');
      } else if (mode === 'signin') {
        const { error } = await client.auth.signInWithPassword({ email: address, password });
        if (error) throw error;
        location.assign('/app');
      } else if (mode === 'recovery') {
        const { error } = await client.auth.resetPasswordForEmail(address, { redirectTo: `${location.origin}/auth/callback?next=/update-password` });
        if (error) throw error;
        setStatus('If an account exists for this address, a reset link is on its way. Open it in this browser.'); setSent(true);
      } else {
        const { data: { user }, error: userError } = await client.auth.getUser();
        if (userError || !user) throw Error('Open a valid password reset link before setting your password.');
        if (password !== fields.get('confirm')) throw Error('The passwords do not match.');
        const { error } = await client.auth.updateUser({ password });
        if (error) throw error;
        setSent(true); form.reset(); setStatus('Password updated. You can return to your workspace.');
      }
    } catch (error) { setStatus((error as Error).message); }
    finally { setBusy(false); }
  }
  return <main id="main" className="access-page"><section className="access-story"><Brand dark/><div><div className="eyebrow">YOUR SHOP, CONNECTED</div><h1>A good day starts<br/>with a clear view.</h1><p>Your sales, stock and people belong in one workspace. Start with a secure account for your organization.</p><Link className="button ghost" href="/workspace">Explore the demo</Link></div><small>Retalivo · Built for retail teams in Pakistan</small></section><section className="access-form"><Link className="back-link" href="/">Back to Retalivo</Link><div><span className="eyebrow light">{mode === 'signup' ? 'ACCOUNT REGISTRATION' : 'ACCOUNT ACCESS'}</span><h2>{title}</h2><p>{description}</p>{!sent && <form onSubmit={submit}>{mode === 'signup' && <label className="field">Your name<input name="name" autoComplete="name" required maxLength={100}/></label>}{mode !== 'password' && <label className="field">Email address<input name="email" type="email" autoComplete="email" required maxLength={200}/></label>}{mode !== 'recovery' && <label className="field">{mode === 'password' ? 'New password' : 'Password'}<input name="password" type="password" autoComplete={mode === 'signin' ? 'current-password' : 'new-password'} required minLength={mode === 'signin' ? 8 : 12} maxLength={128}/>{mode === 'signup' && <small>At least 12 characters. Never reuse your email password.</small>}</label>}{mode === 'password' && <label className="field">Confirm new password<input name="confirm" type="password" autoComplete="new-password" required minLength={12} maxLength={128}/></label>}{mode === 'signup' && <p className="access-note">Pilot activation is reviewed separately. Creating an account does not start a paid subscription or a timed trial.</p>}<button className="button" disabled={busy}>{busy ? 'Please wait…' : action}</button></form>}{status && <p className="form-status" role="status">{status}</p>}{sent && mode === 'signup' && <button className="button outline" disabled={busy} onClick={async () => {setBusy(true);try {const { error } = await browserClient().auth.resend({ type: 'signup', email, options: { emailRedirectTo: `${location.origin}/auth/callback` } });if(error)throw error;setStatus('Verification email requested. Check your inbox and spam folder.');}catch(error){setStatus((error as Error).message)}finally{setBusy(false)}}}>Resend verification email</button>}{mode === 'signin' && <div className="account-links"><Link href="/forgot-password">Forgot your password?</Link><span>New here? <Link href="/sign-up">Create an account</Link></span></div>}{mode === 'signup' && <p className="access-note">Already registered? <Link href="/sign-in">Sign in</Link></p>}{mode === 'recovery' && <p className="access-note"><Link href="/sign-in">Return to sign in</Link></p>}{sent && mode === 'password' && <Link className="button" href="/app">Open workspace</Link>}</div><small>Your organization’s records are protected by tenant permissions.</small></section></main>;
}
