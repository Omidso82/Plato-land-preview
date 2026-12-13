import assert from 'node:assert/strict';
import test from 'node:test';
import { consumeIrSignupConfirmationCallback, isIrSignupConfirmationCallback, isPositiveAuthNotice, resendSignupEmailOptions, signupEmailRedirectTo } from '../src/authEmailRedirect.js';

test('signup confirmation keeps the domain-specific destinations', () => {
  assert.equal(signupEmailRedirectTo('https://platoland.ir'), 'https://platoland.ir/account/');
  assert.equal(signupEmailRedirectTo('https://platoland.xyz'), 'https://platoland.xyz/account/');
  assert.equal(signupEmailRedirectTo('https://platoland.org'), 'https://platoland.org/');
  assert.equal(signupEmailRedirectTo('https://hotfix-auth-profile-registra.plato-land-preview.pages.dev'), 'https://c80f140d.plato-land-preview.pages.dev/account/');
});

test('only IR resend overrides the Supabase Site URL', () => {
  assert.deepEqual(resendSignupEmailOptions('https://platoland.ir'), {
    options: { emailRedirectTo: 'https://platoland.ir/account/' },
  });
  assert.deepEqual(resendSignupEmailOptions('https://platoland.xyz'), {});
  assert.deepEqual(resendSignupEmailOptions('https://platoland.org'), {});
  assert.deepEqual(resendSignupEmailOptions('https://hotfix-auth-profile-registra.plato-land-preview.pages.dev'), {
    options: { emailRedirectTo: 'https://c80f140d.plato-land-preview.pages.dev/account/' },
  });
});

test('only an IR signup callback is treated as email confirmation', () => {
  assert.equal(isIrSignupConfirmationCallback({ hostname: 'platoland.ir', search: '', hash: '#access_token=x&type=signup' }), true);
  assert.equal(isIrSignupConfirmationCallback({ hostname: 'platoland.ir', search: '?type=signup', hash: '' }), true);
  assert.equal(isIrSignupConfirmationCallback({ hostname: 'platoland.org', search: '', hash: '#type=signup' }), false);
  assert.equal(isIrSignupConfirmationCallback({ hostname: 'platoland.xyz', search: '?type=signup', hash: '' }), false);
  assert.equal(isIrSignupConfirmationCallback({ hostname: 'platoland.ir', search: '', hash: '#type=recovery' }), false);
});

test('email confirmation callback is consumed once and cannot sign out a later login', () => {
  const callback = { current: true };
  assert.equal(consumeIrSignupConfirmationCallback(callback), true);
  assert.equal(callback.current, false);
  assert.equal(consumeIrSignupConfirmationCallback(callback), false);
  assert.equal(callback.current, false);
});

test('successful IR email confirmation is styled as a success notice', () => {
  assert.equal(isPositiveAuthNotice('ایمیل شما با موفقیت تأیید شد. اکنون با همان ایمیل و رمز عبور وارد شوید.'), true);
  assert.equal(isPositiveAuthNotice('درخواست ارسال دوباره ثبت شد.'), true);
  assert.equal(isPositiveAuthNotice('اطلاعات ورود صحیح نیست.'), false);
  assert.equal(isPositiveAuthNotice('ارسال مجدد انجام نشد. کمی بعد دوباره تلاش کن.'), false);
});
