export function signupEmailRedirectTo(origin) {
  if (origin === 'https://platoland.ir') return 'https://platoland.ir/account/';
  if (origin === 'https://platoland.xyz') return 'https://platoland.xyz/account/';
  return 'https://platoland.org/';
}

export function resendSignupEmailOptions(origin) {
  if (origin === 'https://platoland.ir') {
    return { options: { emailRedirectTo: 'https://platoland.ir/account/' } };
  }
  return {};
}

export function isIrSignupConfirmationCallback(location) {
  if (location?.hostname !== 'platoland.ir') return false;
  const query = new URLSearchParams(location.search || '');
  const hash = new URLSearchParams(String(location.hash || '').replace(/^#/, ''));
  return query.get('type') === 'signup' || hash.get('type') === 'signup';
}
