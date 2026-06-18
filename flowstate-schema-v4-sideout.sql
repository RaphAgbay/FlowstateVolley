-- ═══════════════════════════════════════════════════════════════
-- FlowState v4 — Sideout efficiency support
-- Run AFTER flowstate-schema-v3-members-rpc.sql.
-- Paste in Supabase → SQL Editor → New query → Run.
-- ═══════════════════════════════════════════════════════════════

-- Track who served each rally + the opponent's rotation at the time.
-- Both nullable for backward compatibility with historical rallies.
alter table public.rallies
  add column if not exists server text
    check (server in ('us', 'them'));

alter table public.rallies
  add column if not exists opp_rotation int
    check (opp_rotation between 1 and 6);

-- Index for the sideout-efficiency queries that filter by server
create index if not exists rallies_server_idx
  on public.rallies(server)
  where server is not null;

-- Verify:
--   select count(*) from public.rallies where server is null;   -- historical rallies
--   select count(*) from public.rallies where server is not null; -- new rallies after this deploy
