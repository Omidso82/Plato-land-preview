import assert from 'node:assert/strict';
import test from 'node:test';
import { isValidSignupOtp, normalizeSignupOtp } from '../src/authEmailOtp.js';

test('normalizes Persian and Arabic numerals and whitespace to ASCII digits', () => {
  assert.equal(normalizeSignupOtp('۱۲۳ ۴۵۶'), '123456');
  assert.equal(normalizeSignupOtp('١٢٣ ٤٥٦'), '123456');
});

test('accepts only six ASCII digits', () => {
  assert.equal(isValidSignupOtp('123456'), true);
  assert.equal(isValidSignupOtp('۱۲۳۴۵۶'), false);
  assert.equal(isValidSignupOtp('12345'), false);
  assert.equal(isValidSignupOtp('1234567'), false);
  assert.equal(isValidSignupOtp('12a456'), false);
});

test('normalizes before validating a pasted localized code', () => {
  assert.equal(isValidSignupOtp(normalizeSignupOtp(' ۱۲۳۴۵۶ ')), true);
  assert.equal(isValidSignupOtp(normalizeSignupOtp('۱۲۳۴۵x')), false);
});
