import type { NextFunction, Request, RequestHandler, Response } from 'express';
import { createRemoteJWKSet, decodeProtectedHeader, jwtVerify, JWTVerifyGetKey } from 'jose';
import { config } from '../config';
import { q } from '../db';
import { AppError } from '../errors';

let jwks: JWTVerifyGetKey | undefined;

type SupabaseAuthUser = {
  id?: string;
  email?: string | null;
  email_confirmed_at?: string | null;
  confirmed_at?: string | null;
  app_metadata?: { aal?: string };
};

function rejectedTokenError() {
  return new AppError('UNAUTHENTICATED', 401, 'Your session is invalid or has expired.');
}

function isTokenValidationError(error: any): boolean {
  const code = String(error?.code ?? '');
  return code.startsWith('ERR_JWT_') ||
    code.startsWith('ERR_JWS_') ||
    code === 'ERR_JOSE_ALG_NOT_ALLOWED' ||
    code === 'ERR_JWKS_NO_MATCHING_KEY';
}

function authProviderUnavailable() {
  return new AppError(
    'AUTH_PROVIDER_UNAVAILABLE',
    503,
    'We could not verify your sign-in right now. Please try again shortly.',
    true,
  );
}

async function fetchSupabaseUser(token: string, cfg: ReturnType<typeof config>): Promise<SupabaseAuthUser> {
  const supabaseUrl = cfg.SUPABASE_URL.replace(/\/+$/, '');
  if (!supabaseUrl || !cfg.SUPABASE_PUBLISHABLE_KEY) throw authProviderUnavailable();
  const response = await fetch(supabaseUrl + '/auth/v1/user', {
    headers: {
      apikey: cfg.SUPABASE_PUBLISHABLE_KEY,
      authorization: 'Bearer ' + token,
    },
    signal: AbortSignal.timeout(8000),
  });
  if (!response.ok) {
    let responseText = '';
    try {
      responseText = JSON.stringify(await response.clone().json());
    } catch {
      // Use the HTTP status when Supabase does not return JSON.
    }
    if (/invalid.?api.?key|api.?key/i.test(responseText)) throw authProviderUnavailable();
    if (response.status === 401 || response.status === 403) throw rejectedTokenError();
    throw authProviderUnavailable();
  }
  const user = await response.json() as SupabaseAuthUser;
  if (!user.id) throw authProviderUnavailable();
  return user;
}

async function verify(token: string) {
  const cfg = config();
  if (cfg.LOCAL_AUTH_STUB_SYNC) {
    const user = await fetchSupabaseUser(token, cfg);
    return {
      sub: user.id,
      email: user.email ?? undefined,
      role: 'authenticated',
      aud: cfg.JWT_AUDIENCE,
      aal: user.app_metadata?.aal,
      email_confirmed_at: user.email_confirmed_at ?? user.confirmed_at ?? null,
    };
  }

  const algorithm = decodeProtectedHeader(token).alg;
  const supabaseUrl = cfg.SUPABASE_URL.replace(/\/+$/, '');
  const issuer = cfg.JWT_ISSUER || (supabaseUrl ? supabaseUrl + '/auth/v1' : '');
  const jwksUrl = cfg.SUPABASE_JWKS_URL || (supabaseUrl ? supabaseUrl + '/auth/v1/.well-known/jwks.json' : '');

  // Legacy Supabase projects use HS256, whose private key is not exposed by JWKS.
  // Ask Supabase Auth to validate that token rather than putting its signing secret in this app.
  if (algorithm === 'HS256' && supabaseUrl && cfg.SUPABASE_PUBLISHABLE_KEY) {
    const user = await fetchSupabaseUser(token, cfg);
    return { sub: user.id, email: user.email ?? undefined, role: 'authenticated', aud: cfg.JWT_AUDIENCE };
  }

  const useJwks = Boolean(jwksUrl && algorithm !== 'HS256');
  const opts: any = { audience: cfg.JWT_AUDIENCE, algorithms: useJwks ? ['RS256', 'ES256', 'EdDSA'] : ['HS256'] };
  if (issuer) opts.issuer = issuer;
  if (useJwks) {
    jwks ??= createRemoteJWKSet(new URL(jwksUrl));
    return (await jwtVerify(token, jwks, opts)).payload;
  }
  return (await jwtVerify(token, new TextEncoder().encode(cfg.SUPABASE_JWT_SECRET), opts)).payload;
}
/** Validates signature, issuer, audience, expiry. The JWT is identity only — never a source of roles/KYC/permissions. */
export const requireAuth: RequestHandler = async (req, _res, next) => {
  try {
    const h = req.header('authorization') ?? '';
    const m = /^Bearer (.+)$/i.exec(h);
    if (!m) throw new AppError('UNAUTHENTICATED', 401, 'Sign in required.');
    const p = await verify(m[1]).catch((error: any) => {
      if (error instanceof AppError) throw error;
      if (isTokenValidationError(error)) throw rejectedTokenError();
      console.warn(JSON.stringify({
        level: 'warn',
        request_id: req.id,
        msg: 'Supabase token verification is unavailable',
        code: String(error?.code ?? 'UNKNOWN'),
      }));
      throw authProviderUnavailable();
    });
    if (!p.sub || p.role === 'anon') throw new AppError('UNAUTHENTICATED', 401, 'Sign in required.');
    if (config().LOCAL_AUTH_STUB_SYNC) {
      await q('insert into auth.users (id, email, email_confirmed_at) values ($1,$2,$3) ' +
              'on conflict (id) do update set email=excluded.email, email_confirmed_at=excluded.email_confirmed_at',
        [String(p.sub), p.email ?? null, (p as any).email_confirmed_at ?? null],
      );
    }
    req.auth = { userId: String(p.sub), email: p.email as string | undefined, aal: String((p as any).aal ?? 'aal1'), token: m[1] };
    next();
  } catch (e) {
    next(e);
  }
};

/** Staff authorisation: roles come from server-owned user_roles, re-read on EVERY request; MFA enforced. */
export const requireRoles = (...allowed: string[]): RequestHandler => async (req, _res, next) => {
  try {
    const cfg = config();
    if (!req.auth) throw new AppError('UNAUTHENTICATED', 401, 'Sign in required.');
    if (cfg.REQUIRE_STAFF_MFA && req.auth.aal !== 'aal2') {
      throw new AppError('MFA_REQUIRED', 403, 'Multi-factor authentication is required for staff actions.');
    }
    const r = await q<{ role_code: string }>(
      `select role_code from user_roles where auth_user_id = $1 and revoked_at is null and (expires_at is null or expires_at > now())`,
      [req.auth.userId],
    );
    const roles = r.rows.map((x) => x.role_code);
    if (!roles.some((x) => allowed.includes(x) || x === 'super_admin' && allowed.includes('super_admin'))) {
      if (cfg.NODE_ENV === 'development') {
        console.warn(JSON.stringify({
          level: 'warn',
          request_id: req.id,
          msg: 'staff authorization denied',
          user_id: req.auth.userId,
          roles,
          allowed_roles: allowed,
        }));
      }
      throw new AppError('FORBIDDEN', 403, 'You do not have permission for this action.');
    }
    req.staff = { roles };
    next();
  } catch (e) {
    next(e);
  }
};

export const activeRole = (req: Request, allowed: string[]) => req.staff!.roles.find((r) => allowed.includes(r)) ?? req.staff!.roles[0];
export type { NextFunction, Response };
