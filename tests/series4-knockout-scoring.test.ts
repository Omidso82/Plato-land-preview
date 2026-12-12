import { parseSeries4KnockoutScore } from '../src/series4KnockoutScoring.ts';

Deno.test('all 30 valid knockout scores are accepted in both player directions', () => {
  let count = 0;
  for (let winner = 5; winner <= 7; winner++) {
    for (let loser = 0; loser <= 4; loser++) {
      for (const [a, b] of [[winner, loser], [loser, winner]]) {
        const parsed = parseSeries4KnockoutScore(`${a}-${b}`);
        if (!parsed || parsed[0] !== a || parsed[1] !== b) {
          throw new Error(`rejected valid result ${a}-${b}`);
        }
        count++;
      }
    }
  }
  if (count !== 30) throw new Error(`expected 30 valid outcomes, received ${count}`);
});

Deno.test('out-of-range, ties, unsafe and malformed knockout scores are rejected', () => {
  for (let a = -1; a <= 8; a++) {
    for (let b = -1; b <= 8; b++) {
      const expected = (a >= 5 && a <= 7 && b >= 0 && b <= 4)
        || (b >= 5 && b <= 7 && a >= 0 && a <= 4);
      if (Boolean(parseSeries4KnockoutScore(`${a}-${b}`)) !== expected) {
        throw new Error(`unexpected acceptance for ${a}-${b}`);
      }
    }
  }
  for (const value of ['5-5', '7-5', '8-0', '0-8', '-1-5', '5-4.5', '', 'abc-5', '9007199254740992-0']) {
    if (parseSeries4KnockoutScore(value)) throw new Error(`accepted invalid result ${value}`);
  }
});
