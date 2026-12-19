const R14_STAGING_CALLBACK = 'https://c80f140d.plato-land-preview.pages.dev/account/';
const R14_STAGING_BRANCH_ORIGIN = 'https://hotfix-auth-profile-registra.plato-land-preview.pages.dev';
const R03_STAGING_ORIGIN = 'https://stability-work14-r02.plato-land-preview.pages.dev';
const R03_STAGING_CALLBACK = `${R03_STAGING_ORIGIN}/account/`;

export function signupEmailRedirectTo(origin) {
  if (origin === 'https://platoland.ir') return 'https://platoland.ir/account/';
  if (origin === 'https://platoland.xyz') return 'https://platoland.xyz/account/';
  if (origin === R14_STAGING_BRANCH_ORIGIN) return R14_STAGING_CALLBACK;
  if (origin === R03_STAGING_ORIGIN) return R03_STAGING_CALLBACK;
  return 'https://platoland.org/';
}

export function resendSignupEmailOptions(origin) {
  if (origin === 'https://platoland.ir') {
    return { options: { emailRedirectTo: 'https://platoland.ir/account/' } };
  }
  if (origin === R14_STAGING_BRANCH_ORIGIN) {
    return { options: { emailRedirectTo: R14_STAGING_CALLBACK } };
  }
  if (origin === R03_STAGING_ORIGIN) {
    return { options: { emailRedirectTo: R03_STAGING_CALLBACK } };
  }
  return {};
}

const PASSWORD_RESET_CALLBACKS = new Map([
  ['https://platoland.org', 'https://platoland.org/account/'],
  ['https://platoland.ir', 'https://platoland.ir/account/'],
  ['https://platoland.xyz', 'https://platoland.xyz/account/'],
  [R14_STAGING_BRANCH_ORIGIN, R14_STAGING_CALLBACK],
  ['https://c80f140d.plato-land-preview.pages.dev', R14_STAGING_CALLBACK],
  [R03_STAGING_ORIGIN, R03_STAGING_CALLBACK],
]);

export function passwordResetRedirectTo(origin) {
  return PASSWORD_RESET_CALLBACKS.get(origin) ?? null;
}

export function isSignupConfirmationCallback(location) {
  const supportedHost = location?.hostname === 'platoland.ir' || location?.hostname === new URL(R03_STAGING_ORIGIN).hostname;
  if (!supportedHost || (location?.pathname && location.pathname !== '/account/')) return false;
  const query = new URLSearchParams(location.search || '');
  const hash = new URLSearchParams(String(location.hash || '').replace(/^#/, ''));
  return query.get('type') === 'signup' || hash.get('type') === 'signup';
}

export function consumeSignupConfirmationCallback(callbackRef) {
  if (callbackRef?.current !== true) return false;
  callbackRef.current = false;
  return true;
}

export function isPositiveAuthNotice(notice) {
  return /^(اگر این ایمیل|اگر حساب|حساب ساخته شد|ورود موفق|رمز عبور با موفقیت|ایمیل شما با موفقیت تأیید شد|درخواست ارسال دوباره ثبت شد|کد هشت‌رقمی تأیید به ایمیل فرستاده شد)/.test(String(notice || ''));
}
