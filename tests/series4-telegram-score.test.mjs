import assert from 'node:assert/strict';
import test from 'node:test';
import { formatSeries4TelegramScore } from '../src/series4TelegramMatchScore.mjs';

test('associates each unequal score with its own player inside an isolate', () => {
  assert.equal(
    formatSeries4TelegramScore('Player_A', 'بازیکن ب', 10, 0),
    '\u2068Player_A (\u206610\u2069)\u2069 — \u2068بازیکن ب (\u20660\u2069)\u2069',
  );
});

test('preserves a recorded zero and labels a missing score separately', () => {
  assert.equal(
    formatSeries4TelegramScore('بازیکن الف', 'Player_B', null, 0),
    '\u2068بازیکن الف (\u2066—\u2069)\u2069 — \u2068Player_B (\u20660\u2069)\u2069',
  );
});
