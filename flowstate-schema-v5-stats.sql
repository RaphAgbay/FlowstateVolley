-- ═══════════════════════════════════════════════════════════════
-- FlowState v5 — Rally stat tracking
-- Adds stat_type + stat_team to rallies.
-- Run AFTER flowstate-schema-v4-sideout.sql.
-- Paste in Supabase → SQL Editor → New query → Run.
-- ═══════════════════════════════════════════════════════════════

alter table public.rallies
  add column if not exists stat_type text
    check (stat_type in ('kill', 'ace', 'service_error', 'unforced_error', 'none'));

alter table public.rallies
  add column if not exists stat_team text
    check (stat_team in ('us', 'them'));

-- Validation: stat_team must be consistent with winner per spec rules.
-- Our kill / ace → winner='us', stat_team='us'
-- Their kill / ace → winner='them', stat_team='them'
-- Our service_error / unforced_error → winner='them', stat_team='us'
-- Their service_error / unforced_error → winner='us', stat_team='them'
-- stat_type='none' → stat_team='null'
alter table public.rallies
  drop constraint if exists rallies_stat_consistency;
alter table public.rallies
  add constraint rallies_stat_consistency check (
    (stat_type = 'none' and stat_team is null)
    or (stat_type is null)
    or (stat_type in ('kill', 'ace') and stat_team = winner)
    or (stat_type in ('service_error', 'unforced_error') and stat_team != winner)
  );

create index if not exists rallies_stat_idx on public.rallies(stat_type)
  where stat_type is not null and stat_type != 'none';
