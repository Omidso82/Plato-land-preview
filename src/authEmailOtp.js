const PERSIAN_DIGITS = '۰۱۲۳۴۵۶۷۸۹';
const ARABIC_DIGITS = '٠١٢٣٤٥٦٧٨٩';

export function normalizeSignupOtp(value) {
  return String(value ?? '')
    .replace(/[۰-۹]/g, (digit) => String(PERSIAN_DIGITS.indexOf(digit)))
    .replace(/[٠-٩]/g, (digit) => String(ARABIC_DIGITS.indexOf(digit)))
    .replace(/\s/g, '');
}

export function isValidSignupOtp(value) {
  return /^[0-9]{8}$/.test(String(value ?? ''));
}

// Only the specific Auth errors enter the OTP recovery path; never bypass server verification.
export function isSignupEmailCooldown(error) {
  return error?.code === 'over_email_send_rate_limit' || (Number(error?.status) === 429 && /for security purposes.*after \d+ seconds?/i.test(String(error?.message ?? '')));
}

export function isEmailUnconfirmed(error) {
  return error?.code === 'email_not_confirmed' || /email not confirmed/i.test(String(error?.message ?? ''));
}

export function isSignupEmailAddress(email) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(String(email ?? ''));
}
