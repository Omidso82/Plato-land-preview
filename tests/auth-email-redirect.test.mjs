import assert from 'node:assert/strict';
import test from 'node:test';
import { consumeSignupConfirmationCallback, isSignupConfirmationCallback, isPositiveAuthNotice, passwordResetRedirectTo, resendSignupEmailOptions, signupEmailRedirectTo } from '../src/authEmailRedirect.js';

test('signup confirmation keeps the domain-specific destinations', () => {
  assert.equal(signupEmailRedirectTo('https://platoland.ir'), 'https://platoland.ir/account/');
  assert.equal(signupEmailRedirectTo('https://platoland.xyz'), 'https://platoland.xyz/account/');
  assert.equal(signupEmailRedirectTo('https://platoland.org'), 'https://platoland.org/');
  assert.equal(signupEmailRedirectTo('https://hotfix-auth-profile-registra.plato-land-preview.pages.dev'), 'https://c80f140d.plato-land-preview.pages.dev/account/');
  assert.equal(signupEmailRedirectTo('https://stability-work14-r02.plato-land-preview.pages.dev'), 'https://stability-work14-r02.plato-land-preview.pages.dev/account/');
});

test('IR and exact R03 staging resend override the Supabase Site URL', () => {
  assert.deepEqual(resendSignupEmailOptions('https://platoland.ir'), {
    options: { emailRedirectTo: 'https://platoland.ir/account/' },
  });
  assert.deepEqual(resendSignupEmailOptions('https://platoland.xyz'), {});
  assert.deepEqual(resendSignupEmailOptions('https://platoland.org'), {});
  assert.deepEqual(resendSignupEmailOptions('https://hotfix-auth-profile-registra.plato-land-preview.pages.dev'), {
    options: { emailRedirectTo: 'https://c80f140d.plato-land-preview.pages.dev/account/' },
  });
  assert.deepEqual(resendSignupEmailOptions('https://stability-work14-r02.plato-land-preview.pages.dev'), {
    options: { emailRedirectTo: 'https://stability-work14-r02.plato-land-preview.pages.dev/account/' },
  });
});

test('signup confirmation is handled only on the IR and exact R03 staging preview origins', () => {
  assert.equal(isSignupConfirmationCallback({ hostname: 'platoland.ir', pathname: '/account/', search: '', hash: '#access_token=x&type=signup' }), true);
  assert.equal(isSignupConfirmationCallback({ hostname: 'platoland.ir', pathname: '/account/', search: '?type=signup', hash: '' }), true);
  assert.equal(isSignupConfirmationCallback({ hostname: 'stability-work14-r02.plato-land-preview.pages.dev', pathname: '/account/', search: '', hash: '#access_token=x&type=signup' }), true);
  assert.equal(isSignupConfirmationCallback({ hostname: 'other-branch.plato-land-preview.pages.dev', pathname: '/account/', search: '?type=signup', hash: '' }), false);
  assert.equal(isSignupConfirmationCallback({ hostname: 'platoland.org', pathname: '/account/', search: '', hash: '#type=signup' }), false);
  assert.equal(isSignupConfirmationCallback({ hostname: 'platoland.xyz', pathname: '/account/', search: '?type=signup', hash: '' }), false);
  assert.equal(isSignupConfirmationCallback({ hostname: 'platoland.ir', pathname: '/account/', search: '', hash: '#type=recovery' }), false);
});

test('email confirmation callback is consumed once and cannot sign out a later login', () => {
  const callback = { current: true };
  assert.equal(consumeSignupConfirmationCallback(callback), true);
  assert.equal(callback.current, false);
  assert.equal(consumeSignupConfirmationCallback(callback), false);
  assert.equal(callback.current, false);
});

test('successful IR email confirmation is styled as a success notice', () => {
  assert.equal(isPositiveAuthNotice('ایمیل شما با موفقیت تأیید شد. اکنون با همان ایمیل و رمز عبور وارد شوید.'), true);
  assert.equal(isPositiveAuthNotice('درخواست ارسال دوباره ثبت شد.'), true);
  assert.equal(isPositiveAuthNotice('اطلاعات ورود صحیح نیست.'), false);
  assert.equal(isPositiveAuthNotice('ارسال مجدد انجام نشد. کمی بعد دوباره تلاش کن.'), false);
  assert.equal(isPositiveAuthNotice('کد هشت‌رقمی تأیید به ایمیل فرستاده شد. آن را وارد کن.'), true);
});

test('password recovery uses the exact callback for each supported domain and preview', () => {
  assert.equal(passwordResetRedirectTo('https://platoland.org'), 'https://platoland.org/account/');
  assert.equal(passwordResetRedirectTo('https://platoland.ir'), 'https://platoland.ir/account/');
  assert.equal(passwordResetRedirectTo('https://platoland.xyz'), 'https://platoland.xyz/account/');
  assert.equal(passwordResetRedirectTo('https://hotfix-auth-profile-registra.plato-land-preview.pages.dev'), 'https://c80f140d.plato-land-preview.pages.dev/account/');
  assert.equal(passwordResetRedirectTo('https://c80f140d.plato-land-preview.pages.dev'), 'https://c80f140d.plato-land-preview.pages.dev/account/');
  assert.equal(passwordResetRedirectTo('https://stability-work14-r02.plato-land-preview.pages.dev'), 'https://stability-work14-r02.plato-land-preview.pages.dev/account/');
});

test('password recovery fails closed for unknown or lookalike origins', () => {
  assert.equal(passwordResetRedirectTo('https://unknown.plato-land-preview.pages.dev'), null);
  assert.equal(passwordResetRedirectTo('https://platoland.ir.attacker.example'), null);
  assert.equal(passwordResetRedirectTo('http://platoland.ir'), null);
});
