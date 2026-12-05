'use client';

import { FormEvent, useState } from 'react';
import Link from 'next/link';
import { createClient } from '@/utils/supabase/client';

type SetupStep = 'password' | 'authenticator' | 'complete';

export default function SetPasswordPage() {
  const [step, setStep] = useState<SetupStep>('password');
  const [password, setPassword] = useState('');
  const [confirmation, setConfirmation] = useState('');
  const [factorId, setFactorId] = useState('');
  const [qrCode, setQrCode] = useState('');
  const [secret, setSecret] = useState('');
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  async function savePassword(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError('');
    if (password !== confirmation) {
      setError('The passwords do not match.');
      return;
    }

    setBusy(true);
    const supabase = createClient();
    const { error: passwordError } = await supabase.auth.updateUser({ password });
    if (passwordError) {
      setBusy(false);
      setError(passwordError.message);
      return;
    }

    const { data: factors, error: factorsError } = await supabase.auth.mfa.listFactors();
    if (factorsError) {
      setBusy(false);
      setError('Password saved, but authenticator setup could not continue. Reload this page to try again.');
      return;
    }

    if (factors.totp.some((factor) => factor.status === 'verified')) {
      setBusy(false);
      setStep('complete');
      return;
    }

    const { data, error: enrollError } = await supabase.auth.mfa.enroll({
      factorType: 'totp',
      friendlyName: 'Zola Admin',
    });
    setBusy(false);
    if (enrollError || !data.totp?.qr_code) {
      setError(enrollError?.message || 'Could not start authenticator setup. Please try again.');
      return;
    }

    setFactorId(data.id);
    setQrCode(data.totp.qr_code);
    setSecret(data.totp.secret);
    setStep('authenticator');
  }

  async function verifyAuthenticator(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setError('');
    const supabase = createClient();
    const { data: challenge, error: challengeError } = await supabase.auth.mfa.challenge({ factorId });
    if (challengeError) {
      setBusy(false);
      setError(challengeError.message);
      return;
    }
    const { error: verifyError } = await supabase.auth.mfa.verify({
      factorId,
      challengeId: challenge.id,
      code,
    });
    setBusy(false);
    if (verifyError) {
      setError('That code was not accepted. Check the authenticator app and try again.');
      return;
    }
    setStep('complete');
  }

  return (
    <main className="auth-page"><section className="auth-card"><div className="auth-brand"><span className="brand-mark">z</span><span>Zola staff access</span></div>
      {step === 'password' && (
        <>
          <h1>Create your admin password</h1>
          <p>Choose a password, then set up an authenticator for staff sign-in.</p>
          <form onSubmit={savePassword} style={{ display: 'grid', gap: 10 }}>
            <label htmlFor="password">New password</label>
            <input id="password" type="password" value={password} onChange={(event) => setPassword(event.target.value)} minLength={12} required autoComplete="new-password" />
            <label htmlFor="confirmation">Confirm password</label>
            <input id="confirmation" type="password" value={confirmation} onChange={(event) => setConfirmation(event.target.value)} minLength={12} required autoComplete="new-password" />
            {error && <p role="alert">{error}</p>}
            <button type="submit" disabled={busy}>{busy ? 'Saving…' : 'Save password and continue'}</button>
          </form>
        </>
      )}

      {step === 'authenticator' && (
        <>
          <h1>Set up your authenticator</h1>
          <p>Scan this QR code with an authenticator app. If scanning is unavailable, enter the setup key manually.</p>
          {qrCode && <img src={qrCode} alt="Authenticator setup QR code" width={220} height={220} />}
          <p><strong>Manual setup key:</strong> <code>{secret}</code></p>
          <form onSubmit={verifyAuthenticator} style={{ display: 'grid', gap: 10 }}>
            <label htmlFor="code">Six-digit authenticator code</label>
            <input id="code" value={code} onChange={(event) => setCode(event.target.value)} inputMode="numeric" pattern="[0-9]{6}" minLength={6} maxLength={6} required autoComplete="one-time-code" />
            {error && <p role="alert">{error}</p>}
            <button type="submit" disabled={busy}>{busy ? 'Checking…' : 'Verify authenticator'}</button>
          </form>
        </>
      )}

      {step === 'complete' && (
        <>
          <h1>Setup complete</h1>
          <p>Your password and authenticator are ready. Sign in to continue.</p>
          <Link href="/login?setup=done">Go to sign in</Link>
        </>
      )}
    </section></main>
  );
}