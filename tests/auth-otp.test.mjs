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
