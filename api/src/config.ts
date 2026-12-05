import { z } from 'zod';

const bool = (d: boolean) =>
  z.preprocess((v) => (v === undefined || v === '' ? d : String(v).toLowerCase() === 'true'), z.boolean());

const schema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().default(4000),
  DATABASE_URL: z.string().min(1),
  DB_SET_ROLE: z.string().default('service_role'),
  SUPABASE_URL: z.string().optional().default(''),
  SUPABASE_PUBLISHABLE_KEY: z.string().optional().default(''),
  KYC_DATA_ENCRYPTION_KEY: z.string().optional().default(''),
  LOCAL_AUTH_STUB_SYNC: bool(false),
  SUPABASE_JWKS_URL: z.string().optional().default(''),
  SUPABASE_JWT_SECRET: z.string().optional().default(''),
  JWT_ISSUER: z.string().optional().default(''),
  JWT_AUDIENCE: z.string().default('authenticated'),
  REQUIRE_STAFF_MFA: bool(true),
  CORS_ORIGINS: z.string().default('http://localhost:3000'),
  PROVIDER_MODE: z.enum(['mock']).default('mock'),
  PROVIDER_WEBHOOK_SECRET_MOCK: z.string().default('change-me-dev-only'),
  RISK_PAYOUT_VELOCITY_24H: z.coerce.number().default(5),
  RISK_NEW_DEST_WINDOW_MINUTES: z.coerce.number().default(60),
  RISK_NEW_DEST_MIN_AMOUNT_MINOR: z.coerce.number().default(5_000_000),
});

export type Config = z.infer<typeof schema>;

export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
  const cfg = schema.parse({
    ...env,
    SUPABASE_URL: env.SUPABASE_URL || env.NEXT_PUBLIC_SUPABASE_URL || '',
    SUPABASE_PUBLISHABLE_KEY: env.SUPABASE_PUBLISHABLE_KEY || env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY || '',
  });
  if (cfg.LOCAL_AUTH_STUB_SYNC && cfg.NODE_ENV !== 'development') {
    throw new Error('LOCAL_AUTH_STUB_SYNC is development-only');
  }
  if (!cfg.SUPABASE_JWKS_URL && !cfg.SUPABASE_JWT_SECRET) {
    throw new Error('Set SUPABASE_JWKS_URL or SUPABASE_JWT_SECRET to verify Supabase access tokens');
  }
  if (cfg.NODE_ENV === 'production') {
    if (Buffer.from(cfg.KYC_DATA_ENCRYPTION_KEY, 'base64').length !== 32) {
      throw new Error('KYC_DATA_ENCRYPTION_KEY must be a base64-encoded 32-byte key in production');
    }
    if (cfg.PROVIDER_WEBHOOK_SECRET_MOCK === 'change-me-dev-only') {
      throw new Error('Refusing to start in production with the default mock webhook secret');
    }
    if (!cfg.REQUIRE_STAFF_MFA) throw new Error('REQUIRE_STAFF_MFA must be true in production');
  }
  return cfg;
}

let cached: Config | undefined;
export const config = (): Config => (cached ??= loadConfig());
export const resetConfigForTests = (c?: Config) => { cached = c; };
