import test from 'node:test';
import assert from 'node:assert/strict';
import { persianDisplayText } from '../src/persianDisplayText.ts';

test('normalizes Arabic yeh and kaf in Persian prose', () => {
  assert.equal(persianDisplayText('سري اول، ١٠ كا آيتم'), 'سری اول، ١٠ کا آیتم');
});
test('preserves Persian letters, joining controls, Latin text and digits', () => {
  const value = 'ثبت‌نام مسابقه TEST01 ۱۲۳';
  assert.equal(persianDisplayText(value), value);
  assert.equal(persianDisplayText(''), '');
});
