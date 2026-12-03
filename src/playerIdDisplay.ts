/** Resolve submitted/historical Plato IDs to each player's current bank ID for display. */
export async function resolveCurrentPlatoIds(client: any, platoIds: string[]): Promise<Map<string, string>> {
  const normalized = [...new Set(platoIds.map(value => value.trim().toLocaleLowerCase()).filter(Boolean))];
  if (!normalized.length) return new Map();
  const { data, error } = await client
    .from('plato_land_temp_player_id_history')
    .select('plato_id_normalized,player_id,ended_at')
    .in('plato_id_normalized', normalized);
  if (error) throw error;
  const playerIds = [...new Set((data || []).map((row: any) => String(row.player_id)))];
  if (!playerIds.length) return new Map();
  const { data: current, error: currentError } = await client
    .from('plato_land_temp_player_id_history')
    .select('player_id,plato_id')
    .is('ended_at', null)
    .in('player_id', playerIds);
  if (currentError) throw currentError;
  const currentByPlayer = new Map<string, string>();
  for (const row of current || []) currentByPlayer.set(String(row.player_id), String(row.plato_id));
  const resolved = new Map<string, string>();
  for (const row of data || []) {
    const alias = String(row.plato_id_normalized);
    const currentId = currentByPlayer.get(String(row.player_id));
    if (currentId) resolved.set(alias, currentId);
  }
  return resolved;
}
