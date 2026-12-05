import { supabase, getCurrentUser, updatePassword } from './supabase.js';

const form = document.getElementById('resetForm');
const passwordInput = document.getElementById('newPassword');
const confirmInput = document.getElementById('confirmPassword');
const button = document.getElementById('resetBtn');
const status = document.getElementById('status');

function show(message, type = '') {
  status.textContent = message;
  status.className = 'auth-status ' + type;
}

let recoveryReady = false;

async function checkRecoverySession() {
  const { data: { session }, error } = await supabase.auth.getSession();
  if (error) throw error;
  recoveryReady = Boolean(session?.user);
  if (!recoveryReady) {
    show('This password reset link is invalid or has expired. Request a new one from the sign-in page.', 'error');
    button.disabled = true;
  }
}

supabase.auth.onAuthStateChange((event, session) => {
  if ((event === 'PASSWORD_RECOVERY' || event === 'SIGNED_IN') && session?.user) {
    recoveryReady = true;
    button.disabled = false;
    show('Choose your new password below.', 'ok');
  }
});

form.addEventListener('submit', async event => {
  event.preventDefault();
  if (!recoveryReady) {
    show('Open the password reset link from your email first.', 'error');
    return;
  }
  const password = passwordInput.value;
  if (password.length < 8) {
    show('Your password must contain at least 8 characters.', 'error');
    return;
  }
  if (password !== confirmInput.value) {
    show('The passwords do not match.', 'error');
    return;
  }

  button.disabled = true;
  show('Updating your password…');
  try {
    await updatePassword(password);
    await supabase.auth.signOut();
    localStorage.removeItem('bigexSession');
    show('Password updated. Redirecting you to sign in…', 'ok');
    setTimeout(() => location.replace('login.html?password=updated'), 900);
  } catch (error) {
    show(error.message || 'Could not update your password. Request a fresh reset link and try again.', 'error');
    button.disabled = false;
  }
});

checkRecoverySession().catch(error => {
  console.error(error);
  show(error.message || 'Could not verify this password reset link.', 'error');
  button.disabled = true;
});
