import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const ui=readFileSync(new URL('../src/AdaptiveTournamentAdmin.tsx',import.meta.url),'utf8');

test('existing selected draft only shows owner edit shortcut, never allocates a new series',()=>{
  assert.match(ui,/const selectedDraft=Boolean\(data\?\.event\.id===id&&data\.event\.status==='draft'&&data\.owner&&data\.details&&!data\.registrationOpen\)/);
  assert.match(ui,/\{selectedDraft&&data&&<section[^\n]*onClick=\{goToExistingDraft\}>ویرایش پیش‌نویس موجود/);
  assert.match(ui,/ref=\{draftPanel\}/);
  assert.match(ui,/draftPanel\.current\.open=true;draftPanel\.current\.scrollIntoView/);
  assert.match(ui,/kind:'edit-details',title:String/);
});
test('same game pending guards both the new form and submission, without relaxing other game or started series',()=>{
  assert.match(ui,/data\.rules\.game_code===selectedSeries\.game_code&&!\['ongoing','completed'\]\.includes\(data\.event\.status\)/);
  assert.match(ui,/if\(pendingSameGame\)\{setDefineError\([^\n]*return;\}/);
  assert.match(ui,/disabled=\{busy\|\|!selectedSeries\|\|pendingSameGame\}>ساخت پیش‌نویس/);
});
test('successful definition collapses creation panel; conflicts do not raise a misleading page-wide error',()=>{
  assert.match(ui,/fetchAdmin<\{id:string\}>\('',command\);if\(createPanel\.current\)createPanel\.current\.open=false/);
  assert.match(ui,/if\(command\.kind==='define'\)\{\s*setDefineError\(message\.includes\('شمارهٔ سری قابل رد کردن نیست'\)/);
  assert.match(ui,/\}else setError\(message\);/);
});
