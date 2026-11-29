import { redirect } from 'next/navigation';
import { createClient as createSupabaseClient } from '@/utils/supabase/server';

const BASE = process.env.API_BASE_URL ?? 'http://localhost:4000/v1';

export class ApiError extends Error { constructor(public code: string, message: string, public status: number) { super(message); } }

async function call(method: string, path: string, body?: unknown) {
  const supabase = createSupabaseClient();
  const { data: { user }, error: userError } = await supabase.auth.getUser();
  if (userError?.name === 'AuthSessionMissingError') redirect('/login');
  if (userError) throw userError;
  if (!user) redirect('/login');

  const { data: { session }, error: sessionError } = await supabase.auth.getSession();
  if (sessionError) throw sessionError;
  if (!session) redirect('/login');

  const { data: assurance, error: assuranceError } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
  if (assuranceError) throw assuranceError;
  if (assurance.currentLevel !== 'aal2') redirect('/login?e=mfa');

  const res = await fetch(BASE + path, {
    method, cache: 'no-store',
    headers: { 'content-type': 'application/json', authorization: `Bearer ${session.access_token}` },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const json = await res.json().catch(() => ({}));
  if (res.status === 401 || json?.error?.code === 'MFA_REQUIRED') redirect('/login');
  if (!res.ok) throw new ApiError(json?.error?.code ?? 'ERROR', json?.error?.message ?? 'Request failed', res.status);
  return json.data;
}
export const get = (path: string) => call('GET', path);
export const post = (path: string, body: unknown) => call('POST', path, body);

/** Server-action helper: runs the call, returns a flash message instead of throwing into the UI. */
export async function run(fn: () => Promise<unknown>): Promise<string> {
  try { await fn(); return 'Done.'; } catch (e: any) { if (e?.digest?.startsWith?.('NEXT_REDIRECT')) throw e; return `${e.code ?? 'ERROR'}: ${e.message}`; }
}
