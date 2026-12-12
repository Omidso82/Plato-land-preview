import assert from 'node:assert/strict';
import test from 'node:test';
import { isIrSignupConfirmationCallback, resendSignupEmailOptions, signupEmailRedirectTo } from '../src/authEmailRedirect.js';

test('signup confirmation keeps the domain-specific destinations', () => {
  assert.equal(signupEmailRedirectTo('https://platoland.ir'), 'https://platoland.ir/account/');
  assert.equal(signupEmailRedirectTo('https://platoland.xyz'), 'https://platoland.xyz/account/');
  assert.equal(signupEmailRedirectTo('https://platoland.org'), 'https://platoland.org/');
});

test('only IR resend overrides the Supabase Site URL', () => {
  assert.deepEqual(resendSignupEmailOptions('https://platoland.ir'), {
    options: { emailRedirectTo: 'https://platoland.ir/account/' },
  });
  assert.deepEqual(resendSignupEmailOptions('https://platoland.xyz'), {});
  assert.deepEqual(resendSignupEmailOptions('https://platoland.org'), {});
});

test('only an IR signup callback is treated as email confirmation', () => {
  assert.equal(isIrSignupConfirmationCallback({ hostname: 'platoland.ir', search: '', hash: '#access_token=x&type=signup' }), true);
  assert.equal(isIrSignupConfirmationCallback({ hostname: 'platoland.ir', search: '?type=signup', hash: '' }), true);
  assert.equal(isIrSignupConfirmationCallback({ hostname: 'platoland.org', search: '', hash: '#type=signup' }), false);
  assert.equal(isIrSignupConfirmationCallback({ hostname: 'platoland.xyz', search: '?type=signup', hash: '' }), false);
  assert.equal(isIrSignupConfirmationCallback({ hostname: 'platoland.ir', search: '', hash: '#type=recovery' }), false);
});
