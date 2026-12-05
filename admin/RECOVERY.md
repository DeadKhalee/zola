# Admin sign-in recovery

Use this one-time local helper only when password recovery email is not usable and you have access to the Supabase project.

## Recover one existing staff account

From the repository root, run:

    node .\admin\scripts\recover-staff-account.mjs

The helper requires the Supabase Project URL and a secret/service-role key. Get the key from Supabase Project Settings → API. Type it only into the helper's hidden prompt. Never paste it into chat, the browser address bar, source code, or admin/.env.local.

The helper finds one exact email match, verifies that the account is email-confirmed and has an active row in public.user_roles, and asks for explicit confirmation before changing anything. It changes only that user's password. It never creates or deletes Auth users or grants staff roles. If you choose to remove MFA, all authenticator factors for that user are removed and Supabase may sign out active sessions. Choosing no preserves existing factors.

If MFA was removed, rebuild the admin portal and sign in with the new password while leaving the authenticator code blank. The portal will show a QR code to enroll a replacement authenticator. Save recovery codes from your authenticator provider somewhere private.

If the helper says the email is unconfirmed or the user has no active staff role, stop and use the normal Supabase email confirmation or existing-super-admin role grant workflow. The helper will not bypass either check.

## Rebuild the local portal

In a second PowerShell window, run:

    cd "C:\Users\Nthanda\Documents\PROJECTS\zola\zola"
    docker compose -p zola-local up -d --build --force-recreate admin

Then open http://localhost:3000/login and complete the steps above.
