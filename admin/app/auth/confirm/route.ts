import { createServerClient } from '@supabase/ssr';
import type { EmailOtpType } from '@supabase/supabase-js';
import { NextRequest, NextResponse } from 'next/server';
import { getSupabaseConfig } from '@/utils/supabase/config';

const acceptedTypes: EmailOtpType[] = ['invite', 'recovery'];

export async function GET(request: NextRequest) {
  const code = request.nextUrl.searchParams.get('code');
  const tokenHash = request.nextUrl.searchParams.get('token_hash');
  const type = request.nextUrl.searchParams.get('type') as EmailOtpType | null;

  // Both the code exchange (PKCE) and token-hash email templates land here.
  // Always send successful invitation/recovery links to the password setup page.
  const successResponse = NextResponse.redirect(new URL('/set-password', request.url));
  const { url, key } = getSupabaseConfig();
  const supabase = createServerClient(url, key, {
    cookies: {
      getAll() {
        return request.cookies.getAll();
      },
      setAll(cookiesToSet) {
        cookiesToSet.forEach(({ name, value }) => request.cookies.set(name, value));
        cookiesToSet.forEach(({ name, value, options }) => successResponse.cookies.set(name, value, options));
      },
    },
  });

  let error: { message: string } | null = null;
  if (code) {
    ({ error } = await supabase.auth.exchangeCodeForSession(code));
  } else if (tokenHash && type && acceptedTypes.includes(type)) {
    ({ error } = await supabase.auth.verifyOtp({ token_hash: tokenHash, type }));
  } else {
    error = { message: 'Missing or unsupported invitation/reset token.' };
  }

  if (error) {
    const errorResponse = NextResponse.redirect(new URL('/login?e=invite', request.url));
    return errorResponse;
  }
  return successResponse;
}