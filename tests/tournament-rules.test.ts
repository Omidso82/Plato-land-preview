import { assertEquals } from 'jsr:@std/assert';
import { readTournamentRules, type TournamentRulesV1 } from '../src/tournamentRules.ts';

const valid = {
  schema_version: 1, rules_revision: 1, game_code: 'backgammon',
  format: 'groups_knockout', capacity_unit: 'players', seeding: 'ranked',
  knockout: { third_place: true, allow_bye: true },
  group: { size: 4, legs: 1, qualifiers: 2, points: { win: 3, draw: 0, loss: 0 }, tie_breakers: ['head_to_head'] },
} satisfies TournamentRulesV1;

Deno.test('validates versioned rules without assigning rules to legacy events', () => {
  assertEquals(readTournamentRules(valid), valid);
  for (const candidate of [undefined, {}, { ...valid, schema_version: 2 }, { ...valid, rules_revision: 0 },
    { ...valid, group: { ...valid.group, qualifiers: 4 } },
    { ...valid, group: { ...valid.group, tie_breakers: ['head_to_head', 'head_to_head'] } },
    { ...valid, format: 'knockout_only' }]) {
    assertEquals(readTournamentRules(candidate), undefined);
  }
  const { group: _, ...direct } = valid;
  const mench: TournamentRulesV1 = { ...direct, format: 'knockout_only', game_code: 'mench' };
  assertEquals(readTournamentRules(mench), mench);
});
