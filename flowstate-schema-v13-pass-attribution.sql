-- ═══════════════════════════════════════════════════════════════
-- FlowState v13 — Per-player pass attribution
--
-- v12 added pass_quality (1-2-3 team rating). v13 adds the passer's
-- identity so coaches can answer "Sara passed, Jenny killed" in the
-- same rally without conflating the two touches.
--
-- Why a column, not a join table:
--   • There's at most ONE passer per rally (the receiver of the serve),
--     so a 1:1 column is the right cardinality. A join table would be
--     over-engineering.
--   • Existing per-rally attribution (rally.player_id for the scorer)
--     uses the same flat pattern — keeping pass_player_id parallel
--     makes the schema readable.
--
-- ON DELETE SET NULL: if a player is removed from the roster mid-
-- season, their historical rally attributions go to null rather than
-- nuking the rally row. Reception stats lose that attribution but
-- the rally + score + kill chain stays intact.
--
-- Idempotent. Safe to re-run.
--
-- Run AFTER flowstate-schema-v12-pass-quality.sql.
-- Paste in Supabase → SQL Editor → New query → Run.
-- ═══════════════════════════════════════════════════════════════

begin;

-- 1. The passer column. UUID FK to players(id). Nullable on purpose —
--    coaches will skip pass attribution often (libero off the bench,
--    quick scramble plays, etc.) and that's fine data, not a bug.
alter table public.rallies
  add column if not exists pass_player_id uuid
    references public.players(id) on delete set null;

-- 2. Partial index — only non-null rows are interesting for the
--    per-player reception leaderboard. Skip indexing the larger
--    null-passer majority.
create index if not exists rallies_pass_player_idx
  on public.rallies(pass_player_id)
  where pass_player_id is not null;

commit;

-- ── Verify ──
-- Column exists with the correct FK:
--   select column_name, data_type, is_nullable
--   from information_schema.columns
--   where table_schema='public' and table_name='rallies' and column_name='pass_player_id';
--
-- FK constraint exists:
--   select conname, pg_get_constraintdef(oid)
--   from pg_constraint
--   where conrelid='public.rallies'::regclass and conname like '%pass_player%';
--
-- Index exists:
--   select indexname, indexdef from pg_indexes
--   where schemaname='public' and tablename='rallies' and indexname='rallies_pass_player_idx';
