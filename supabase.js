import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const SUPABASE_URL = 'https://yczragtkgtqtngdodkgk.supabase.co';
const SUPABASE_ANON_KEY = 'sb_publishable_D_aTvmUW5fVsGNYDQgjKBQ_JgyCGpBU';

export const supabase = createClient(SUPABASE_URL, SUPABASE_ANON_KEY);
export const ADMIN_EMAIL = 'igetobiloluwa36@gmail.com';

const appUrl = () => window.location.origin;

export async function getCurrentUser() {
  const { data: { user }, error } = await supabase.auth.getUser();
  if (error) throw error;
  return user;
}

export async function ensureProfile(user) {
  if (!user) return null;
  const email = String(user.email || '').trim().toLowerCase();
  const fullName = String(
    user.user_metadata?.full_name ||
    user.user_metadata?.name ||
    ''
  ).trim();

  const { data, error } = await supabase.from('profiles')
    .upsert({ id: user.id, email, full_name: fullName }, { onConflict: 'id' })
    .select()
    .single();

  if (error) throw error;
  return data;
}

export async function signInWithGoogle() {
  const { error } = await supabase.auth.signInWithOAuth({
    provider: 'google',
    options: {
      redirectTo: `${appUrl()}/login.html`,
      queryParams: { prompt: 'select_account' }
    }
  });
  if (error) throw error;
}

export async function signUpWithEmail(email, password, fullName) {
  const normalized = String(email || '').trim().toLowerCase();
  if (!normalized || !password) throw new Error('Email and password are required.');
  const { data, error } = await supabase.auth.signUp({
    email: normalized,
    password,
    options: {
      data: { full_name: String(fullName || '').trim() },
      emailRedirectTo: `${appUrl()}/login.html`
    }
  });
  if (error) throw error;
  return data;
}

export async function signInWithPassword(email, password) {
  const normalized = String(email || '').trim().toLowerCase();
  if (!normalized || !password) throw new Error('Email and password are required.');
  const { data, error } = await supabase.auth.signInWithPassword({
    email: normalized,
    password
  });
  if (error) throw error;
  return data;
}

export async function requestPasswordReset(email) {
  const normalized = String(email || '').trim().toLowerCase();
  if (!normalized) throw new Error('Enter your email address.');
  const { error } = await supabase.auth.resetPasswordForEmail(normalized, {
    redirectTo: `${appUrl()}/reset-password.html`
  });
  if (error) throw error;
}

export async function updatePassword(password) {
  if (!password || password.length < 8) {
    throw new Error('Your new password must contain at least 8 characters.');
  }
  const { data, error } = await supabase.auth.updateUser({ password });
  if (error) throw error;
  return data;
}

export async function signOut() {
  const { error } = await supabase.auth.signOut();
  if (error) throw error;
  localStorage.removeItem('bigexSession');
}
