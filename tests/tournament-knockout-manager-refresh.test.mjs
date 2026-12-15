import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const manager = await readFile(new URL('../src/TournamentKnockoutManager.tsx', import.meta.url), 'utf8');

test('the manager refresh reloads authoritative registration status and knockout snapshot', () => {
  const refresh = manager.match(/async function refreshManagerState\(\) \{[\s\S]*?\n  \}/)?.[0];
  assert.ok(refresh, 'the manager needs an explicit combined refresh');
  assert.match(refresh, /await loadTournaments\(\)/);
  assert.match(refresh, /await loadSnapshot\(tournamentId\)/);
  assert.match(manager, /onClick=\{\(\) => void refreshManagerState\(\)\}/);
});

test('registration-query failures clear the stale draw gate fail-closed', () => {
  const load = manager.match(/const loadTournaments = useCallback\(async \(\): Promise<Tournament\[\] \| null> => \{[\s\S]*?\n  \}, \[selectedId\]\);/)?.[0];
  assert.ok(load, 'the tournament query must return fresh rows or null');
  assert.match(load, /registration_open/);
  assert.match(load, /setTournaments\(\[\]\); setSelectedId\(''\); setSnapshot\(null\)/);
});
