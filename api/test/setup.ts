process.env.NODE_ENV = 'test';
process.env.DATABASE_URL = process.env.TEST_DATABASE_URL ?? 'postgres://zola_api@localhost:54329/zola_test';
process.env.SUPABASE_JWT_SECRET = 'test-secret-test-secret-test-secret-123456';
process.env.PROVIDER_WEBHOOK_SECRET_MOCK = 'whsec_test';
process.env.REQUIRE_STAFF_MFA = 'true';
