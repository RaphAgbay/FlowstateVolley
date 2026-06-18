-- ═══════════════════════════════════════════════════════════════
-- FlowState — DIAGNOSTIC ONLY (reads nothing-changing; safe to run)
--
-- Goal: find out WHERE each match's true set results live, so we know
-- whether the Record/Sets-Won fix belongs in the `sets` table, in the
-- `completed_sets` JSON, or in the matches.sets_won_* columns.
--
-- For your most recent 12 completed matches it shows, side by side:
--   • sets_won_us / sets_won_them   → what the columns currently say
--   • n_completed_sets_json         → how many sets are recorded in the
--                                     completed_sets JSON on the match
--   • n_set_rows                    → how many rows exist in the sets table
--   • n_completed_set_rows          → how many of those are status='completed'
--
-- HOW TO READ IT:
--   - If n_completed_sets_json > 0 but n_set_rows = 0  → the truth is in
--     the JSON; the backfill (which counts the sets table) zeroed them.
--     Fix = read from completed_sets.
--   - If n_completed_set_rows > 0 but sets_won_* are still 0 → the trigger
--     / backfill logic is the problem.
--
-- Paste into Supabase → SQL Editor → New query → Run.
-- ═══════════════════════════════════════════════════════════════

select
  id,
  our_team,
  opponent_team,
  sets_won_us,
  sets_won_them,
  jsonb_array_length(coalesce(completed_sets::jsonb, '[]'::jsonb)) as n_completed_sets_json,
  (select count(*) from public.sets s where s.match_id = m.id)                              as n_set_rows,
  (select count(*) from public.sets s where s.match_id = m.id and s.status = 'completed')   as n_completed_set_rows
from public.matches m
where status = 'completed'
order by created_at desc
limit 12;
