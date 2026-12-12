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
