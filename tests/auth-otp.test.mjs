import assert from 'node:assert/strict';
import test from 'node:test';
import { isValidSignupOtp, normalizeSignupOtp } from '../src/authEmailOtp.js';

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
  const guidance = 'کد تأیید ۸ رقمی به ایمیل شما ارسال شد. لطفاً صندوق ورودی و در صورت عدم دریافت، پوشه هرزنامه (Spam) را بررسی کنید.';
  assert.equal(app.split(guidance).length - 1, 1);
});
