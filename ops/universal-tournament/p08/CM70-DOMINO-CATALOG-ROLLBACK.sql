-- CM70: only remove the exact Domino row before any official use. Preserve all competition data.
BEGIN;
DO $check$
BEGIN
 IF EXISTS (SELECT 1 FROM private.p02_external_series WHERE league_code='official_domino') THEN
  RAISE EXCEPTION 'CM70 Domino already in use: preserve catalog and all series';
 END IF;
 DELETE FROM private.p02_league_game WHERE league_code='official_domino' AND game_code='domino'
 AND game_label='دومینو' AND suspension_source_min=1 AND suspension_next_series=2 AND game_aliases=ARRAY['Domino']::text[];
END
$check$;
COMMIT;
