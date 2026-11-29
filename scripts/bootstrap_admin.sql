-- Grant the FIRST super_admin. Run once, manually, with a DB owner connection, after that person has signed up in Supabase Auth.
-- Usage: psql "$DATABASE_URL" -v email="'you@company.com'" -v granter_email="'cofounder@company.com'" -f scripts/bootstrap_admin.sql
-- A role grant needs a distinct granting identity (granted_by <> auth_user_id): use a second trusted person/account.
-- After this, all further grants happen in the admin portal (audited, super_admin only). Then ENROL MFA for the account.
insert into public.user_roles (auth_user_id, role_code, granted_by, grant_reason)
select u.id, 'super_admin', g.id, 'bootstrap'
from auth.users u, auth.users g where u.email = :email and g.email = :granter_email;
