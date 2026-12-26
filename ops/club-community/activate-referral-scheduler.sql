-- Explicit release step only, after reviewed deployment and gates. Existing cron extension.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname='plato-club-referral-awards') THEN
    PERFORM cron.schedule('plato-club-referral-awards','* * * * *','SELECT private.cm154_award_referrals();');
  ELSE
    RAISE EXCEPTION 'Referral cron already exists; verify exact owner/command before proceeding';
  END IF;
END $$;
-- Rollback: SELECT cron.unschedule('plato-club-referral-awards'); preserve ledger and referral records.
