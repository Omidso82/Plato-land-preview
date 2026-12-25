import test from 'node:test';
import assert from 'node:assert/strict';
import {adaptScannerWorkerSuccessToReviewPayload as adapt,extractTelegramLineCandidates} from '../supabase/functions/plato-id-scanner-worker/_shared/plato-id-scanner-result-adapter.ts';
const input = raw_text => ({raw_text, scan_id:'synthetic-scan',engine:'test',candidates:[]});
test('existing Plato group @ extraction is preserved byte for byte',()=>{
  let original=adapt(input('Name @Example_1\nJustText @Example_1 @Other-ID'));
  assert.equal(original.extraction_rule,'at_sign_v0.2');
  assert.deepEqual(original.ids,['@Example_1','@Other-ID']);
  assert.equal(original.duplicate_audit.duplicate_count,1);
});
test('Telegram lines keep exact ID spelling and ignore obvious non-list UI',()=>{
  let result=adapt(input('Menu\r\n  Test_ABC  \r\nConnecting...\nMessage\n12:05\n/getarchive\nFoo Bar\nنام گروه\nTest_ABC\nTEST_abc\n007\n@Second_ID'), 'telegram_list');
  assert.deepEqual(result.ids,['Test_ABC','TEST_abc','007','Second_ID']);
  assert.equal(result.duplicate_audit.duplicate_count,1);
  assert.equal(result.extraction_rule,'telegram_line_v1');
  assert.equal(result.review_required,true);
});
test('no guessing of split or punctuated OCR lines',()=>{
  assert.deepEqual(extractTelegramLineCandidates('Hello World\nAb.c\nID?\n—\n'),[]);
});
test('candidate offsets refer back to raw OCR line',()=>{
  const text='\n  Ab_123  \r\n@XY\n';
  const candidates=extractTelegramLineCandidates(text);
  assert.equal(text.slice(candidates[0].start,candidates[0].end),'Ab_123');
  assert.equal(text.slice(candidates[1].start,candidates[1].end),'@XY');
});
import {buildDailyScannerReport,buildWeeklyScannerReport,tehranJalaliDateKey,adjacentPersianMonth} from '../src/plato-id-scanner-reports.ts';
test('selected day is used for reporting rather than upload date',()=>{
 const date='2026-12-19';
 const scan={id:'synthetic',created_at:'2026-12-25T10:00:00Z',activity_date:date,status:'completed',ocr_result:{ids:['Example_2']}};
 const oldDay=tehranJalaliDateKey(date+'T12:00:00+03:30');
 const uploadDay=tehranJalaliDateKey(scan.created_at);
 assert.deepEqual(buildDailyScannerReport([scan],oldDay).ids,['Example_2']);
 assert.deepEqual(buildDailyScannerReport([scan],uploadDay).ids,[]);
 assert.equal(buildWeeklyScannerReport([scan],date+'T12:00:00+03:30').rows[0].activeDays[0],true);
});
test('legacy scan grouping remains based on upload date',()=>{
 const scan={id:'legacy',created_at:'2026-12-25T10:00:00Z',status:'completed',ocr_result:{ids:['Legacy_1']}};
 assert.deepEqual(buildDailyScannerReport([scan],tehranJalaliDateKey(scan.created_at)).ids,['Legacy_1']);
});

test('calendar arrows visit exactly the adjacent Persian month at both early and late dates',()=>{
  const early=new Date('2026-12-25T12:00:00Z');
  const azar=adjacentPersianMonth(early,-1);
  assert.equal(tehranJalaliDateKey(azar.toISOString()),'1405/09/01');
  assert.equal(tehranJalaliDateKey(adjacentPersianMonth(azar,1).toISOString()),'1405/10/01');
  const late=new Date('2027-01-19T12:00:00Z');
  assert.equal(tehranJalaliDateKey(adjacentPersianMonth(late,1).toISOString()),'1405/11/01');
  assert.equal(tehranJalaliDateKey(adjacentPersianMonth(late,-1).toISOString()),'1405/09/01');
});
