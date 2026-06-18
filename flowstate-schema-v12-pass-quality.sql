-- ═══════════════════════════════════════════════════════════════
-- FlowState v12 — Serve-receive (pass) quality tracking
--
-- Adds a `pass_quality` column to public.rallies so coaches can log
-- the standard volleyball pass rating (3 = perfect, 2 = limited setter
-- options, 1 = ball just kept in play) on any rally where the OTHER
-- team served. Aces stay tracked via stat_type='ace' (the implicit
-- "0 pass"); this column captures the receivable rallies.
--
-- Notes:
--   • Nullable on purpose — coaches can skip pass tagging without
--     poisoning the row. Old rallies stay valid.
--   • Check constraint locks the value to 1, 2, or 3 (volleyball
--     scale). 0 / 4+ would be a bug, not an edge case.
--   • Indexed because the dashboard's reception-rating card filters
--     `where pass_quality is not null` over the season — without an
--     index that's a full table scan once the season grows.
--   • Pure analytics: does not interact with the momentum engine.
--     Future versions may fold it into the efficiency_delta component;
--     v1 keeps the 40/20/15/15/10 weights untouched.
--
-- Safe to re-run. Idempotent.
--
-- Run AFTER flowstate-schema-v11.sql (any later version is fine).
-- Paste in Supabase → SQL Editor → New query → Run.
-- ═══════════════════════════════════════════════════════════════

begin;

-- 1. Add the column. Smallint is plenty for a 1–3 scale and saves bytes
--    at season scale (every rally row carries it).
alter table public.rallies
  add column if not exists pass_quality smallint;

-- 2. Range check. Drop-and-recreate so re-running this migration won't
--    fail on the duplicate-name error.
alter table public.rallies
  drop constraint if exists rallies_pass_quality_check;
alter table public.rallies
  add constraint rallies_pass_quality_check
  check (pass_quality is null or pass_quality between 1 and 3);

-- 3. Partial index — only non-null rows participate in reception-rating
--    queries, so we skip indexing the (typically larger) null-pass rows
--    (our-serve rallies, unfilled rows, etc).
create index if not exists rallies_pass_quality_idx
  on public.rallies(match_id, pass_quality)
  where pass_quality is not null;

commit;

-- ── Verify ──
-- Column exists:
--   select column_name, data_type from information_schema.columns
--   where table_schema = 'public' and table_name = 'rallies' and column_name = 'pass_quality';
-- Constraint exists:
--   select conname, pg_get_constraintdef(oid) from pg_constraint
--   where conrelid = 'public.rallies'::regclass and conname = 'rallies_pass_quality_check';
-- Index exists:
--   select indexname, indexdef from pg_indexes
--   where schemaname = 'public' and tablename = 'rallies' and indexname = 'rallies_pass_quality_idx';
