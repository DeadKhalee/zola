import readline from 'node:readline';

function askVisible(question) {
  const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
  return new Promise((resolve) => rl.question(question, (answer) => {
    rl.close();
    resolve(answer.trim());
  }));
}

function askHidden(question) {
  const input = process.stdin;
  if (!input.isTTY || typeof input.setRawMode !== 'function') {
    throw new Error('Run this from an interactive PowerShell or VS Code terminal so secrets can be hidden.');
  }
  process.stdout.write(question);
  input.setRawMode(true);
  input.resume();
  return new Promise((resolve, reject) => {
    let value = '';
    const restore = () => {
      input.setRawMode(false);
      input.pause();
      input.removeListener('data', onData);
      process.stdout.write('\n');
    };
    const onData = (chunk) => {
      for (const char of chunk.toString('utf8')) {
        if (char === '\u0003') {
          restore();
          reject(new Error('Cancelled.'));
          return;
        }
        if (char === '\r' || char === '\n') {
          restore();
          resolve(value);
          return;
        }
        if (char === '\u007f' || char === '\b') {
          value = value.slice(0, -1);
          continue;
        }
        if (char >= ' ') value += char;
      }
    };
    input.on('data', onData);
  });
}

function createApi(projectUrl, key) {
  const headers = { apikey: key, Accept: 'application/json' };
  // New sb_secret keys are opaque, not JWTs: send them only as apikey.
  // Legacy service_role keys are JWTs and need the bearer header too.
  if (!key.startsWith('sb_secret_')) headers.Authorization = 'Bearer ' + key;

  return async function request(path, options = {}) {
    const response = await fetch(projectUrl + path, {
      method: options.method ?? 'GET',
      headers: options.body === undefined ? headers : { ...headers, 'Content-Type': 'application/json' },
      body: options.body === undefined ? undefined : JSON.stringify(options.body),
    });
    const raw = await response.text();
    let payload = null;
    try { payload = raw ? JSON.parse(raw) : null; } catch { /* keep response details generic */ }
    if (!response.ok) {
      if (response.status === 401) {
        throw new Error('Supabase rejected the API key (401). Check that you copied the complete Secret key from this same project, not its Publishable key.');
      }
      const message = payload?.msg ?? payload?.message ?? payload?.error_description ?? payload?.error ?? response.statusText;
      throw new Error('Supabase request failed (' + response.status + '): ' + String(message));
    }
    return payload;
  };
}

async function findUserByEmail(request, email) {
  const wanted = email.toLowerCase();
  for (let page = 1; page <= 100; page += 1) {
    const params = new URLSearchParams({ page: String(page), per_page: '1000' });
    const data = await request('/auth/v1/admin/users?' + params.toString());
    const users = data?.users ?? [];
    const user = users.find((candidate) => candidate.email?.toLowerCase() === wanted);
    if (user) return user;
    if (users.length < 1000) return null;
  }
  throw new Error('The user list is unusually large; ask a developer to recover this account safely.');
}

async function main() {
  console.log('\nZola one-time staff account recovery');
  console.log('This changes a password for one existing, active staff account. It never creates, deletes, or grants roles.\n');

  const enteredUrl = await askVisible('Supabase Project URL (https://…supabase.co): ');
  if (!/^https:\/\/[a-z0-9-]+\.supabase\.co\/?$/i.test(enteredUrl)) {
    throw new Error('Enter the HTTPS Project URL shown in Supabase Project Settings → API.');
  }
  const projectUrl = enteredUrl.replace(/\/$/, '');
  const email = (await askVisible('Exact staff email address: ')).toLowerCase();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) throw new Error('That email address does not look valid.');

  const key = (await askHidden('Supabase Secret key (sb_secret_...) or legacy service_role key (hidden): ')).trim();
  if (!key) throw new Error('The Supabase secret key is required.');
  if (key.startsWith('sb_publishable_') || key.startsWith('eyJ') === false && !key.startsWith('sb_secret_')) {
    throw new Error('Use the key under Secret keys (sb_secret_...) or the legacy key labelled service_role. Do not use Publishable or anon.');
  }
  const request = createApi(projectUrl, key);

  const userData = await findUserByEmail(request, email);
  const user = userData;
  if (!user) throw new Error('No existing Supabase Auth user has that exact email. No changes were made.');
  if (user.email_confirmed_at == null) {
    throw new Error('This user email is not confirmed. Confirm it through the normal Supabase invitation/recovery process first; this tool will not bypass email verification.');
  }
  if (user.banned_until && Date.parse(user.banned_until) > Date.now()) {
    throw new Error('This account is currently banned. Resolve that through the normal administrator process first.');
  }

  const roleParams = new URLSearchParams({
    select: 'role_code,revoked_at,expires_at',
    auth_user_id: 'eq.' + user.id,
    revoked_at: 'is.null',
  });
  const roleData = await request('/rest/v1/user_roles?' + roleParams.toString());
  const activeRoles = (roleData ?? []).filter((role) => !role.expires_at || Date.parse(role.expires_at) > Date.now());
  if (activeRoles.length === 0) {
    throw new Error('This account has no active staff role. No password was changed and no role was granted. Ask an existing super admin to review access.');
  }

  const factorData = await request('/auth/v1/admin/users/' + encodeURIComponent(user.id) + '/factors');
  const factors = factorData?.factors ?? [];
  console.log('\nAccount found: ' + user.email);
  console.log('Active staff role(s): ' + activeRoles.map((role) => role.role_code).join(', '));
  console.log('Authenticator factors currently registered: ' + factors.length);

  let removeFactors = false;
  if (factors.length > 0) {
    const choice = (await askVisible('Remove the registered authenticator(s) so you can enroll a new one? Type yes or no: ')).toLowerCase();
    if (!['yes', 'no'].includes(choice)) throw new Error('Enter yes or no. No changes were made.');
    removeFactors = choice === 'yes';
    if (removeFactors) {
      const confirmation = await askVisible('Type REMOVE MFA ' + email + ' to confirm factor removal: ');
      if (confirmation !== 'REMOVE MFA ' + email) throw new Error('Confirmation did not match. No changes were made.');
    }
  }

  const password = await askHidden('New password (at least 12 characters, hidden input): ');
  if (password.length < 12) throw new Error('Use a password with at least 12 characters. No changes were made.');
  const confirmation = await askHidden('Re-enter new password: ');
  if (password !== confirmation) throw new Error('Passwords do not match. No changes were made.');

  const finalConfirmation = await askVisible('\nThis will set a new password for ' + email + (removeFactors ? ' and remove its authenticator factors' : '') + '. Type RESET ' + email + ' to continue: ');
  if (finalConfirmation !== 'RESET ' + email) throw new Error('Confirmation did not match. No changes were made.');

  await request('/auth/v1/admin/users/' + encodeURIComponent(user.id), {
    method: 'PUT',
    body: { password },
  });
  if (removeFactors) {
    for (const factor of factors) {
      await request('/auth/v1/admin/users/' + encodeURIComponent(user.id) + '/factors/' + encodeURIComponent(factor.id), {
        method: 'DELETE',
      });
    }
  }

  console.log('\nRecovery complete. Close this terminal to clear the entered password from memory.');
  if (removeFactors) {
    console.log('All listed authenticators were removed. Existing sessions may have been signed out.');
    console.log('Rebuild the admin portal, sign in with the new password and leave the authenticator code blank; the portal will guide you through setting up a new authenticator.');
  } else {
    console.log('Authenticator factors were preserved. Sign in with the new password and your existing authenticator code.');
  }
}

main().catch((error) => {
  console.error('\nRecovery stopped: ' + error.message);
  process.exitCode = 1;
});
