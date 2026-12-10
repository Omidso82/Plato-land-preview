-- H37: configuration writers may inspect only the singleton paused-mode row.
-- Their row lock uses FOR SHARE, which also requires UPDATE privilege on one column.
-- Grant UPDATE(id) solely for locking and pair it with an RLS policy that makes every
-- actual update impossible (WITH CHECK false). No setting can be changed by these roles.
GRANT SELECT (id, mode), UPDATE (id) ON rewards.system_settings
  TO rewards_budget_writer, rewards_catalog_writer, rewards_h20_tier_writer;

CREATE POLICY h37_budget_writer_settings_read
  ON rewards.system_settings FOR SELECT TO rewards_budget_writer
  USING (id = 1);
CREATE POLICY h37_catalog_writer_settings_read
  ON rewards.system_settings FOR SELECT TO rewards_catalog_writer
  USING (id = 1);
CREATE POLICY h37_tier_writer_settings_read
  ON rewards.system_settings FOR SELECT TO rewards_h20_tier_writer
  USING (id = 1);

CREATE POLICY h37_budget_writer_settings_lock
  ON rewards.system_settings FOR UPDATE TO rewards_budget_writer
  USING (id = 1) WITH CHECK (false);
CREATE POLICY h37_catalog_writer_settings_lock
  ON rewards.system_settings FOR UPDATE TO rewards_catalog_writer
  USING (id = 1) WITH CHECK (false);
CREATE POLICY h37_tier_writer_settings_lock
  ON rewards.system_settings FOR UPDATE TO rewards_h20_tier_writer
  USING (id = 1) WITH CHECK (false);
