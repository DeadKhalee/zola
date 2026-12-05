'use client';

import { FormEvent, useState } from 'react';
import Link from 'next/link';
import { createClient } from '@/utils/supabase/client';

function resetErrorMessage(code: string | undefined, message: string) {
  const lower = message.toLowerCase();
  if (code === 'over_email_send_rate_limit') {
    return 'Supabase has temporarily limited email sends to this address. Wait before trying again; the default email service also has a low hourly limit.';
  }
  if (code === 'over_request_rate_limit') {
    return 'Too many requests were made. Wait a few minutes before trying again.';
  }
  if (code === 'email_address_not_authorized') {
    return 'This Supabase project can only send email to authorized recipients with its current mail service. Configure custom SMTP or authorize this address.';
  }
  if (code === 'redirect_to_not_allowed' || (lower.includes('redirect') && lower.includes('not allowed'))) {
    return 'Supabase rejected the return address. In Authentication → URL Configuration, allow http://localhost:3000/auth/confirm.';
  }
  if (code === 'email_provider_disabled') {
    return 'Email and password authentication is disabled for this Supabase project. Enable the email provider in Authentication settings.';
  }
  return 'Supabase could not send the setup email. Check Authentication logs in your Supabase project; the returned error code is ' + (code || 'unavailable') + '.';
}

export default function ResetPasswordRequestPage() {
  const [email, setEmail] = useState('');
  const [sent, setSent] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setError('');
    const supabase = createClient();
    const { error: requestError } = await supabase.auth.resetPasswordForEmail(email, {
      redirectTo: new URL('/auth/confirm', window.location.origin).toString(),
    });
    setBusy(false);
    if (requestError) {
      setError(resetErrorMessage(requestError.code, requestError.message));
      return;
    }
    setSent(true);
  }

  return (
    <main className="auth-page"><section className="auth-card"><div className="auth-brand"><span className="brand-mark">z</span><span>Zola staff access</span></div>
      <h1>Set or reset your password</h1>
      {sent ? (
        <p>If that address belongs to an account, a password setup link has been requested. Check your inbox and spam folder.</p>
      ) : (
        <form onSubmit={submit} style={{ display: 'grid', gap: 10 }}>
          <label htmlFor="email">Work email</label>
          <input id="email" type="email" value={email} onChange={(event) => setEmail(event.target.value)} required autoComplete="email" />
          {error && <p role="alert">{error}</p>}
          <button type="submit" disabled={busy}>{busy ? 'Sending…' : 'Send setup link'}</button>
        </form>
      )}
      <p><Link href="/login">Back to sign in</Link></p>
    </section></main>
  );
}