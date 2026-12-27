import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { isSignupEmailAddress } from '../src/authEmailOtp.js';
import { passwordRecoveryLinkNotice, passwordResetRedirectTo } from '../src/authEmailRedirect.js';

test('valid recovery addresses, including digits, plus and dots, use the shared validator', () => {
  for (const email of ['player93@gmail.com','plato.test+qa@example.com','s@example.net']) assert.equal(isSignupEmailAddress(email.trim()), true);
  for (const email of ['invalid','a@b','a @b.com','a@@b.com']) assert.equal(isSignupEmailAddress(email.trim()), false);
  const source = readFileSync(new URL('../src/App.tsx', import.meta.url), 'utf8');
  const recovery = source.split('async function requestPasswordReset(){')[1].split('async function completePasswordReset')[0];
  assert.match(recovery, /accountEmail\.trim\(\)/);
  assert.match(recovery, /if\(!isSignupEmailAddress\(email\)\)/);
  assert.match(recovery, /resetPasswordForEmail\(email,\{redirectTo\}\)/);
  assert.match(recovery, /authRequestInFlight\.current=true/);
  assert.match(recovery, /finally\{authRequestInFlight\.current=false/);
  assert.equal(passwordResetRedirectTo('https://platoland.ir'), 'https://platoland.ir/account/');
});
test('failed recovery links show safe localized notices with no raw provider data', () => {
  const page = {hostname:'platoland.ir',pathname:'/account/'};
  assert.match(passwordRecoveryLinkNotice({...page,hash:'#type=recovery&error=access_denied&error_code=otp_expired&error_description=SECRET'}), /لینک بازیابی/);
  const generic = passwordRecoveryLinkNotice({...page,search:'?error_code=otp_expired&error_description=SECRET'});
  assert.match(generic, /منقضی/);
  assert.doesNotMatch(generic,/SECRET/);
  assert.equal(passwordRecoveryLinkNotice({...page,hash:'#type=recovery&access_token=fixture'}),'');
  assert.equal(passwordRecoveryLinkNotice({...page,hostname:'platoland.org',hash:'#type=recovery&error=access_denied'}),'');
  assert.equal(passwordRecoveryLinkNotice({...page,pathname:'/',hash:'#type=recovery&error=access_denied'}),'');
});
