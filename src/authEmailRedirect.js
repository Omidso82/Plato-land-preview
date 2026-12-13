const R14_STAGING_CALLBACK = 'https://c80f140d.plato-land-preview.pages.dev/account/';
const R14_STAGING_BRANCH_ORIGIN = 'https://hotfix-auth-profile-registra.plato-land-preview.pages.dev';

export function signupEmailRedirectTo(origin) {
  if (origin === 'https://platoland.ir') return 'https://platoland.ir/account/';
  if (origin === 'https://platoland.xyz') return 'https://platoland.xyz/account/';
  if (origin === R14_STAGING_BRANCH_ORIGIN) return R14_STAGING_CALLBACK;
  return 'https://platoland.org/';
}

export function resendSignupEmailOptions(origin) {
  if (origin === 'https://platoland.ir') {
    return { options: { emailRedirectTo: 'https://platoland.ir/account/' } };
  }
  if (origin === R14_STAGING_BRANCH_ORIGIN) {
    return { options: { emailRedirectTo: R14_STAGING_CALLBACK } };
  }
  return {};
}

export function isIrSignupConfirmationCallback(location) {
  if (location?.hostname !== 'platoland.ir') return false;
  const query = new URLSearchParams(location.search || '');
  const hash = new URLSearchParams(String(location.hash || '').replace(/^#/, ''));
  return query.get('type') === 'signup' || hash.get('type') === 'signup';
}

export function consumeIrSignupConfirmationCallback(callbackRef) {
  if (callbackRef?.current !== true) return false;
  callbackRef.current = false;
  return true;
}

export function isPositiveAuthNotice(notice) {
  return /^(اگر این ایمیل|اگر حساب|حساب ساخته شد|ورود موفق|رمز عبور با موفقیت|ایمیل شما با موفقیت تأیید شد|درخواست ارسال دوباره ثبت شد)/.test(String(notice || ''));
}
