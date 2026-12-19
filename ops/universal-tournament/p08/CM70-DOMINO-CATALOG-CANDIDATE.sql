-- CM70: additive independent official Domino catalog. No event, registration, schema or permission changes.
BEGIN;
INSERT INTO private.p02_league_game(league_code,game_code,game_label,game_aliases)
VALUES ('official_domino','domino','دومینو',ARRAY['Domino']::text[])
ON CONFLICT DO NOTHING;
DO $check$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM private.p02_league_game WHERE league_code='official_domino' AND game_code='domino'
 AND game_label='دومینو' AND suspension_source_min=1 AND suspension_next_series=2 AND game_aliases=ARRAY['Domino']::text[]) THEN
  RAISE EXCEPTION 'CM70 Domino catalog conflict';
 END IF;
 IF private.p02_suspension_target_numbers('official_domino',1) IS DISTINCT FROM ARRAY[2,3] THEN
  RAISE EXCEPTION 'CM70 Domino suspension rule mismatch';
 END IF;
END
$check$;
COMMIT;
