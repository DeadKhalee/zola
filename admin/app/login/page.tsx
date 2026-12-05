import { createClient } from '@/utils/supabase/server';
import { redirect } from 'next/navigation';
import Link from 'next/link';

async function signIn(formData: FormData) {
  'use server';
  const sb = createClient();
  const { error } = await sb.auth.signInWithPassword({ email: String(formData.get('email')), password: String(formData.get('password')) });
  if (error) redirect('/login?e=1');
  const { data: factors, error: factorsError } = await sb.auth.mfa.listFactors();
  if (factorsError) throw factorsError;
  const totp = factors.totp.find((f) => f.status === 'verified');
  if (!totp) redirect('/login?e=nomfa');
  const ch = await sb.auth.mfa.challenge({ factorId: totp.id });
  if (ch.error) redirect('/login?e=1');
  const v = await sb.auth.mfa.verify({ factorId: totp.id, challengeId: ch.data.id, code: String(formData.get('code')) });
  if (v.error || !v.data) redirect('/login?e=code');
  redirect('/');
}

export default function Login({ searchParams }: { searchParams: { e?: string; setup?: string } }) {
  const msg = searchParams.setup === 'done'
    ? 'Password and authenticator setup complete. Sign in below.'
    : searchParams.e === 'nomfa'
      ? 'This account has no verified authenticator. Use the password setup link below first.'
      : searchParams.e === 'invite'
        ? 'That invitation or password link is invalid or expired. Request a new setup link.'
        : searchParams.e === 'mfa'
          ? 'Staff sign-in requires a verified authenticator code.'
          : searchParams.e
            ? 'Sign-in failed. Check your credentials and code.'
            : '';
  return (
    <main className="auth-page"><section className="auth-card"><div className="auth-brand"><span className="brand-mark">z</span><span>Zola staff access</span></div>
      <h1>Sign in to the admin portal</h1>
      <form action={signIn} style={{ display: 'grid', gap: 10 }}>
        <input name="email" type="email" placeholder="Work email" required autoComplete="username" />
        <input name="password" type="password" placeholder="Password" required autoComplete="current-password" />
        <input name="code" inputMode="numeric" pattern="[0-9]{6}" placeholder="6-digit authenticator code" required autoComplete="one-time-code" />
        <button>Sign in</button>
        {msg && <p className="err">{msg}</p>}
      </form>
      <p><Link href="/login/reset">Set or reset your password</Link></p>
    </section></main>
  );
}