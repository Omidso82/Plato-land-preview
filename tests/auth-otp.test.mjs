import assert from 'node:assert/strict';
import test from 'node:test';
import { isValidSignupOtp, normalizeSignupOtp, isSignupEmailCooldown, isEmailUnconfirmed, isSignupEmailAddress } from '../src/authEmailOtp.js';

test('normalizes Persian and Arabic numerals and whitespace to ASCII digits', () => {
  assert.equal(normalizeSignupOtp('۱۲۳۴ ۵۶۷۸'), '12345678');
  assert.equal(normalizeSignupOtp('١٢٣٤ ٥٦٧٨'), '12345678');
});

test('accepts only eight ASCII digits', () => {
  assert.equal(isValidSignupOtp('12345678'), true);
  assert.equal(isValidSignupOtp('۱۲۳۴۵۶۷۸'), false);
  assert.equal(isValidSignupOtp('123456'), false);
  assert.equal(isValidSignupOtp('1234567'), false);
  assert.equal(isValidSignupOtp('123456789'), false);
  assert.equal(isValidSignupOtp('12a45678'), false);
});

test('normalizes before validating a pasted localized code', () => {
  assert.equal(isValidSignupOtp(normalizeSignupOtp(' ۱۲۳۴۵۶۷۸ ')), true);
  assert.equal(isValidSignupOtp(normalizeSignupOtp('۱۲۳۴۵۶۷x')), false);
});

test('verification guidance appears once with the approved email and spam-folder copy', async () => {
  const { readFile } = await import('node:fs/promises');
  const app = await readFile(new URL('../src/App.tsx', import.meta.url), 'utf8');
  const guidance = 'کد تأیید ۸ رقمی را از ایمیل خود وارد کنید. صندوق ورودی و پوشه هرزنامه (Spam) را بررسی کنید؛ اگر کد را دریافت نکرده‌اید، ارسال دوباره را انتخاب کنید.';
  assert.equal(app.split(guidance).length - 1, 1);
});

test('specific signup email cooldown returns to OTP, generic rate limits do not', () => {
  assert.equal(isSignupEmailCooldown({code:'over_email_send_rate_limit',status:429}),true);
  assert.equal(isSignupEmailCooldown({status:429,message:'For security purposes, you can only request this after 54 seconds.'}),true);
  assert.equal(isSignupEmailCooldown({code:'over_request_rate_limit',status:429,message:'Too many requests'}),false);
  assert.equal(isSignupEmailCooldown({status:400,message:'Invalid email'}),false);
});
test('email-not-confirmed code and legacy message are recognized',()=>{
  assert.equal(isEmailUnconfirmed({code:'email_not_confirmed'}),true);
  assert.equal(isEmailUnconfirmed({message:'Email not confirmed'}),true);
  assert.equal(isEmailUnconfirmed({code:'invalid_credentials',message:'Invalid login credentials'}),false);
});

test('resend allows a normal email and rejects malformed addresses',()=>{
  assert.equal(isSignupEmailAddress('cm104-only@example.invalid'),true);
  assert.equal(isSignupEmailAddress('user@gmail.com'),true);
  assert.equal(isSignupEmailAddress('user@gmail'),false);
  assert.equal(isSignupEmailAddress('user name@gmail.com'),false);
});
