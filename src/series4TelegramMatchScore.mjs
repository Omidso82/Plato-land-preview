/**
 * Keep a player's name and score together in plain-text Telegram reports.
 * @param {string} playerA
 * @param {string} playerB
 * @param {number | null} scoreA
 * @param {number | null} scoreB
 */
export function formatSeries4TelegramScore(playerA, playerB, scoreA, scoreB) {
  // Isolate each pair from its RTL surroundings. Isolate the score separately
  // so its order also holds when the player name itself is RTL.
  const pair = (player, score) => `\u2068${player} (\u2066${score ?? '—'}\u2069)\u2069`;
  return `${pair(playerA, scoreA)} — ${pair(playerB, scoreB)}`;
}
