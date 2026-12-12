import assert from 'node:assert/strict';
import test from 'node:test';
import { resendSignupEmailOptions, signupEmailRedirectTo } from '../src/authEmailRedirect.js';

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
