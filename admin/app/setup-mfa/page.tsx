'use client';

import { FormEvent, useEffect, useState } from 'react';
import Link from 'next/link';
import { createClient } from '@/utils/supabase/client';

type SetupState = 'loading' | 'ready' | 'signed-out' | 'existing' | 'unfinished' | 'complete' | 'error';

export default function SetupMfaPage() {
  const [state, setState] = useState<SetupState>('loading');
  const [factorId, setFactorId] = useState('');
  const [qrCode, setQrCode] = useState('');
  const [secret, setSecret] = useState('');
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  useEffect(() => {
    let cancelled = false;
    async function begin() {
      const supabase = createClient();
      const { data: userData, error: userError } = await supabase.auth.getUser();
      if (cancelled) return;
      if (userError || !userData.user) {
        setState('signed-out');
        return;
      }
      const { data: factors, error: factorsError } = await supabase.auth.mfa.listFactors();
      if (cancelled) return;
      if (factorsError) {
        setError('We could not check your authenticator. Sign out and try again.');
        setState('error');
        return;
      }
      if (factors.totp.some((factor) => factor.status === 'verified')) {
        setState('existing');
        return;
      }
      if (factors.totp.length > 0) {
        setState('unfinished');
        return;
      }

      const { data, error: enrollError } = await supabase.auth.mfa.enroll({
        factorType: 'totp',
        friendlyName: 'Zola Admin',
      });
      if (cancelled) return;
      if (enrollError || !data.totp?.qr_code) {
        setError(enrollError?.message || 'Could not start authenticator setup. Please try again.');
        setState('error');
        return;
      }
      setFactorId(data.id);
      setQrCode(data.totp.qr_code);
      setSecret(data.totp.secret);
      setState('ready');
    }
    void begin();
    return () => { cancelled = true; };
  }, []);

  async function verify(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError('');
    if (!/^[0-9]{6}$/.test(code)) {
      setError('Enter the six-digit code shown in your authenticator app.');
      return;
    }
    setBusy(true);
    const supabase = createClient();
    const { data: challenge, error: challengeError } = await supabase.auth.mfa.challenge({ factorId });
    if (challengeError) {
      setBusy(false);
      setError('Could not check the code. Try again.');
      return;
    }
    const { error: verifyError } = await supabase.auth.mfa.verify({
      factorId,
      challengeId: challenge.id,
      code,
    });
    setBusy(false);
    if (verifyError) {
      setError('That code was not accepted. Check your phone time and try the current code again.');
      return;
    }
    setState('complete');
  }

  return (
    <main className="auth-page"><section className="auth-card">
      <div className="auth-brand"><span className="brand-mark">z</span><span>Zola staff access</span></div>
      {state === 'loading' && <p>Checking your sign-in…</p>}
      {state === 'signed-out' && <><h1>Sign in first</h1><p>Your sign-in session is missing or expired. Sign in with your email and password to continue.</p><Link href="/login">Go to sign in</Link></>}
      {state === 'existing' && <><h1>Authenticator already set up</h1><p>Sign in again and enter the current code from your authenticator app.</p><Link href="/login">Back to sign in</Link></>}
      {state === 'unfinished' && <><h1>Finish authenticator setup</h1><p>This account has an unfinished authenticator setup. Ask the portal owner to clear the incomplete setup, then sign in again.</p><Link href="/login">Back to sign in</Link></>}
      {state === 'error' && <><h1>Could not start setup</h1><p role="alert">{error}</p><Link href="/login">Back to sign in</Link></>}
      {state === 'ready' && <>
        <h1>Set up your authenticator</h1>
        <p>Scan this QR code with an authenticator app, then enter the six-digit code it displays.</p>
        {qrCode && <img src={qrCode} alt="Authenticator setup QR code" width={220} height={220} />}
        <p>If you cannot scan it, enter this setup key manually:</p>
        <p><code>{secret}</code></p>
        <form onSubmit={verify} style={{ display: 'grid', gap: 10 }}>
          <label htmlFor="mfa-code">Six-digit code</label>
          <input id="mfa-code" value={code} onChange={(event) => setCode(event.target.value.replace(/\D/g, '').slice(0, 6))} inputMode="numeric" pattern="[0-9]{6}" minLength={6} maxLength={6} required autoComplete="one-time-code" />
          {error && <p role="alert">{error}</p>}
          <button type="submit" disabled={busy}>{busy ? 'Checking…' : 'Verify and continue'}</button>
        </form>
      </>}
      {state === 'complete' && <><h1>Authenticator ready</h1><p>Your staff sign-in has the required second step. Continue to the admin portal.</p><Link href="/">Open admin portal</Link></>}
    </section></main>
  );
}
