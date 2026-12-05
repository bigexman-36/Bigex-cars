import {
  supabase,
  signInWithPassword,
  signUpWithEmail,
  signInWithGoogle,
  requestPasswordReset,
  getCurrentUser,
  ensureProfile
} from './supabase.js';

const form = document.getElementById('authForm');
const emailInput = document.getElementById('email');
const passwordInput = document.getElementById('password');
const fullNameInput = document.getElementById('fullName');
const nameField = document.getElementById('nameField');
const submitBtn = document.getElementById('submitBtn');
const googleBtn = document.getElementById('googleBtn');
const status = document.getElementById('status');
const title = document.getElementById('authTitle');
const intro = document.getElementById('authIntro');
const signinTab = document.getElementById('signinTab');
const signupTab = document.getElementById('signupTab');
const forgotWrap = document.getElementById('forgotWrap');
const forgotBtn = document.getElementById('forgotBtn');

let mode = 'signin';
let completing = false;

function show(message, type = '') {
  status.textContent = message;
  status.className = 'auth-status ' + type;
}

function setMode(nextMode) {
  mode = nextMode;
  const signup = mode === 'signup';
  signinTab.classList.toggle('active', !signup);
  signupTab.classList.toggle('active', signup);
  signinTab.setAttribute('aria-selected', String(!signup));
  signupTab.setAttribute('aria-selected', String(signup));
  nameField.hidden = !signup;
  forgotWrap.hidden = signup;
  passwordInput.autocomplete = signup ? 'new-password' : 'current-password';
  title.textContent = signup ? 'Create your account.' : 'Welcome back.';
  intro.textContent = signup
    ? 'Join BIGEX Cars to save vehicles, contact sellers and manage listings.'
    : 'Sign in to manage your shortlist, enquiries and vehicle listings.';
  submitBtn.textContent = signup ? 'Create account ↗' : 'Sign in ↗';
  show('');
}

async function finishSession(user) {
  if (completing) return;
  completing = true;
  try {
    const profile = await ensureProfile(user);
    localStorage.setItem('bigexSession', JSON.stringify({
      id: user.id,
      email: user.email,
      role: profile?.role || 'buyer'
    }));
    show('Signed in. Taking you to BIGEX Cars…', 'ok');
    location.replace(profile?.role === 'admin' ? 'admin.html' : 'index.html');
  } catch (error) {
    completing = false;
    show(error.message || 'Your account signed in, but profile setup failed.', 'error');
  }
}

async function checkExistingSession() {
  const user = await getCurrentUser();
  if (user) await finishSession(user);
}

signinTab.addEventListener('click', () => setMode('signin'));
signupTab.addEventListener('click', () => setMode('signup'));

googleBtn.addEventListener('click', async () => {
  googleBtn.disabled = true;
  show('Connecting to Google…');
  try {
    await signInWithGoogle();
  } catch (error) {
    show(error.message || 'Google sign-in could not start.', 'error');
    googleBtn.disabled = false;
  }
});

forgotBtn.addEventListener('click', async () => {
  const email = emailInput.value.trim();
  if (!email) {
    show('Enter your email address first, then choose Forgot password.', 'error');
    emailInput.focus();
    return;
  }
  forgotBtn.disabled = true;
  show('Sending password reset instructions…');
  try {
    await requestPasswordReset(email);
    show('If an account exists for that address, password reset instructions have been sent.', 'ok');
  } catch (error) {
    show(error.message || 'Could not send password reset instructions.', 'error');
  } finally {
    forgotBtn.disabled = false;
  }
});

form.addEventListener('submit', async event => {
  event.preventDefault();
  const email = emailInput.value.trim();
  const password = passwordInput.value;
  if (!email || !password) {
    show('Enter your email address and password.', 'error');
    return;
  }
  if (password.length < 8) {
    show('Use a password with at least 8 characters.', 'error');
    return;
  }

  submitBtn.disabled = true;
  show(mode === 'signup' ? 'Creating your account…' : 'Signing you in…');

  try {
    if (mode === 'signup') {
      const fullName = fullNameInput.value.trim();
      if (!fullName) throw new Error('Enter your full name.');
      const data = await signUpWithEmail(email, password, fullName);
      if (data.session && data.user) {
        await finishSession(data.user);
      } else {
        setMode('signin');
        show('Account created. Check your email to confirm your address, then sign in.', 'ok');
      }
    } else {
      const data = await signInWithPassword(email, password);
      if (data.user) await finishSession(data.user);
    }
  } catch (error) {
    show(error.message || 'Authentication failed. Please try again.', 'error');
  } finally {
    submitBtn.disabled = false;
  }
});

supabase.auth.onAuthStateChange((event, session) => {
  if (event === 'SIGNED_IN' && session?.user) {
    // Run after the auth callback returns to avoid holding Supabase's auth lock.
    Promise.resolve().then(() => finishSession(session.user));
  }
});

if (new URLSearchParams(window.location.search).get('password') === 'updated') {
  show('Your password has been updated. Sign in with your new password.', 'ok');
}

checkExistingSession().catch(error => {
  console.error('Could not check existing session:', error);
  show('Could not verify your current session. Please try again.', 'error');
});
