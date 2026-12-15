import { assertEquals } from 'jsr:@std/assert';
import { readTournamentRules, type TournamentRulesV1 } from '../src/tournamentRules.ts';
import fixture from './p02-rules-cases.json' with { type: 'json' };

Deno.test('validates versioned rules without assigning rules to legacy events', () => {
  assertEquals(readTournamentRules(fixture.base) !== undefined, true);
  assertEquals(readTournamentRules(undefined), undefined);
  const { group: _, ...direct } = readTournamentRules(fixture.base)!;
  const mench: TournamentRulesV1 = { ...direct, format: 'knockout_only', game_code: 'mench' };
  assertEquals(readTournamentRules(mench), mench);
});

Deno.test('checks the same policy and numeric cases as PostgreSQL', () => {
  for (const { path, value, valid } of fixture.cases) {
    const candidate: Record<string, unknown> = structuredClone(fixture.base);
    let parent = candidate;
    for (const key of path.slice(0, -1)) parent = parent[key] as Record<string, unknown>;
    parent[path.at(-1)!] = value;
    assertEquals(readTournamentRules(candidate) !== undefined, valid, path.join('.'));
  }
});
