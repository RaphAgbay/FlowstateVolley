-- ═══════════════════════════════════════════════════════════════
-- FlowState v10 — Add "block" as a stat type
--
-- The Quick Stat Panel now offers OUR BLOCK / THEIR BLOCK. The rallies
-- table has two CHECK constraints from v5 that only allow
-- kill/ace/service_error/unforced_error/none, so without this migration
-- every block tag would be silently rejected by the database (the stat
-- save would error and the block would never persist).
--
-- A block is credited to the team that WON the rally (same as a kill or
-- ace), so it joins the "stat_team = winner" branch of the consistency
-- check.
--
-- Existing rows already satisfy the widened constraints, so this is safe
-- to run on live data. Idempotent.
--
-- Run AFTER flowstate-schema-v5-stats.sql (any later version is fine).
-- Paste in Supabase → SQL Editor → New query → Run AS A SINGLE BLOCK.
-- ═══════════════════════════════════════════════════════════════

begin;

-- 1. Allow 'block' in the stat_type domain.
--    The v5 inline column check is auto-named rallies_stat_type_check.
alter table public.rallies drop constraint if exists rallies_stat_type_check;
alter table public.rallies
  add constraint rallies_stat_type_check
  check (stat_type in ('kill', 'block', 'ace', 'service_error', 'unforced_error', 'none'));

-- 2. Keep stat_team consistent with the winner. Block behaves like kill/ace:
--    the blocking team won the rally, so stat_team = winner.
alter table public.rallies drop constraint if exists rallies_stat_consistency;
alter table public.rallies
  add constraint rallies_stat_consistency check (
    (stat_type = 'none' and stat_team is null)
    or (stat_type is null)
    or (stat_type in ('kill', 'block', 'ace') and stat_team = winner)
    or (stat_type in ('service_error', 'unforced_error') and stat_team != winner)
  );

commit;

-- ── Verify ──
-- Both constraints should now list 'block':
--   select conname, pg_get_constraintdef(oid)
--   from pg_constraint
--   where conrelid = 'public.rallies'::regclass
--     and conname in ('rallies_stat_type_check', 'rallies_stat_consistency');
--
-- If step 1's DROP found nothing (constraint named differently in your DB),
-- find the real name with:
--   select conname, pg_get_constraintdef(oid) from pg_constraint
--   where conrelid = 'public.rallies'::regclass and contype = 'c';
