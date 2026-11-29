import { NextRequest, NextResponse } from 'next/server';
import { createClient } from '@/utils/supabase/server';

export async function POST(req: NextRequest) {
  const supabase = createClient();
  const { error } = await supabase.auth.signOut();
  if (error) throw error;

  const res = NextResponse.redirect(new URL('/login', req.url), 303);
  return res;
}
