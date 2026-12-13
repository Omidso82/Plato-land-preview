import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const app = await readFile(new URL('../src/App.tsx', import.meta.url), 'utf8');
const authNotice = await readFile(new URL('../src/authEmailRedirect.js', import.meta.url), 'utf8');
const tempRegistry = await readFile(new URL('../supabase/migrations/20261120104404_plato_land_temporary_player_registry_and_history.sql', import.meta.url), 'utf8');
const series4Registration = await readFile(new URL('../supabase/migrations/20261123135242_series4_registration_isolated_closed.sql', import.meta.url), 'utf8');

test('AUTH-UI-01 has one confirmation/inbox instruction source and preserves retry controls', () => {
  assert.equal((app.match(/صندوق ورودی و پوشهٔ هرزنامه را بررسی کن/g) || []).length, 1);
  assert.match(app, /<h1>تأیید ایمیل<\/h1>/);
  assert.match(app, /ارسال دوبارهٔ ایمیل تأیید/);
  assert.match(app, /بازگشت به ثبت‌نام/);
  assert.match(app, /پس از تأیید موفق، این صفحه ورود را نشان می‌دهد/);
  assert.match(authNotice, /درخواست ارسال دوباره ثبت شد/);
});

test('AUTH-UI-02 retains the form target and requires an authenticated matching profile before RPC', () => {
  assert.match(app, /برای ثبت‌نام در مسابقات، ابتدا وارد حساب کاربری خود شوید/);
  assert.match(app, /ورود به حساب کاربری/);
  assert.ok(app.includes("navigateInternal(regTournament?'/?page=register':'/')"));
  assert.match(app, /canSubmitTournamentRegistration\(\{sessionStatus,userId,profileReady,profileUserId,profile\}\)/);
});

test('REG-UI-01 exposes screenshot upload only when the selected contest requires it', () => {
  assert.match(app, /selected\?\.requireProfileScreenshot===true&&<label className="file-label">/);
  assert.match(app, /پس از ارسال، وضعیت درخواست را از بخش مسابقات من پیگیری کن/);
});

test('legacy temporary series identity remains private and is not guessed from Plato ID', () => {
  assert.match(tempRegistry, /plato_land_temp_player_entries\(player_id,event_key,registration_id/);
  assert.match(tempRegistry, /Temporary player entries owner read[\s\S]*user_roles ur where ur.user_id=auth.uid\(\)[\s\S]*role in \('owner','مالک کل'\)/);
  assert.doesNotMatch(tempRegistry, /auth_uid|auth_user_id|user_id\s+uuid\s+references\s+auth\.users/i);
  assert.ok(series4Registration.includes("where r.user_id = (select auth.uid()) and r.role in ('owner','مالک کل')"));
  assert.doesNotMatch(series4Registration, /auth_uid|auth_user_id|user_id\s+uuid\s+references\s+auth\.users/i);
});
