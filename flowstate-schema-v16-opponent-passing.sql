-- ═══════════════════════════════════════════════════════════════
-- FlowState v16 — Opponent Passing Rate Tracker
--
-- Adds three tables for tracking opponent pass quality per serve,
-- per player, per match — with a persistent scouting roster that
-- reuses across future matches against the same opponent.
--
-- New tables:
--   opponent_teams          — saved opponent team profiles (global roster)
--   opponent_players        — roster per opponent team
--   opponent_passing_events — per-serve pass rating log (0-3 scale)
--
-- Schema change on existing table:
--   matches.opponent_team_id — FK to opponent_teams (nullable, backward-safe)
--
-- RLS pattern mirrors matches/players: owner_user_id for personal access,
-- user_is_club_member() for club-scoped access. A SECURITY DEFINER helper
-- function bridges the FK from opponent_players → opponent_teams so RLS
-- on the child table can check membership without recursive policy loops.
--
-- New RPC:
--   get_opp_team_career_passing(p_opp_team_id) — aggregated passing stats
--   across ALL matches for a saved opponent team (career scouting data).
--
-- Safe to re-run. Idempotent on all DDL.
-- Run AFTER flowstate-schema-v15-club-wide-reads.sql.
-- Paste in Supabase → SQL Editor → New query → Run AS A SINGLE BLOCK.
-- ═══════════════════════════════════════════════════════════════

begin;

-- ─── 1. opponent_teams ────────────────────────────────────────────
-- Global opponent scouting roster. Owned by the creating user; optionally
-- scoped to a club so the whole coaching staff can share profiles.
create table if not exists public.opponent_teams (
  id             uuid primary key default extensions.uuid_generate_v4(),
  owner_user_id  uuid not null references auth.users(id) on delete cascade,
  club_id        uuid references public.clubs(id) on delete set null,
  name           text not null check (char_length(name) between 1 and 80),
  club_name      text,        -- display label for the opponent's club (not our clubs FK)
  level          text,        -- e.g. "U18 AA", "Senior Open"
  notes          text,
  created_at     timestamptz not null default now()
);

create index if not exists opp_teams_owner_idx on public.opponent_teams(owner_user_id);
create index if not exists opp_teams_club_idx  on public.opponent_teams(club_id)
  where club_id is not null;


-- ─── 2. opponent_players ─────────────────────────────────────────
-- Roster for each opponent team. Cascades on team delete.
create table if not exists public.opponent_players (
  id                uuid primary key default extensions.uuid_generate_v4(),
  opponent_team_id  uuid not null references public.opponent_teams(id) on delete cascade,
  name              text not null check (char_length(name) between 1 and 60),
  jersey_number     integer,
  primary_position  text,     -- "Libero", "OH", "S", "MB", "RS", "DS"
  passing_notes     text,
  created_at        timestamptz not null default now()
);

create index if not exists opp_players_team_idx on public.opponent_players(opponent_team_id);


-- ─── 3. opponent_passing_events ──────────────────────────────────
-- One row per serve received, rating the opponent passer 0-3.
-- 0=shank (unplayable), 1=poor (setter constrained), 2=good, 3=perfect.
create table if not exists public.opponent_passing_events (
  id                  uuid primary key default extensions.uuid_generate_v4(),
  match_id            uuid not null references public.matches(id) on delete cascade,
  owner_user_id       uuid not null references auth.users(id) on delete cascade,
  set_number          integer not null,
  rally_number        integer,
  opponent_player_id  uuid not null references public.opponent_players(id) on delete cascade,
  pass_rating         smallint not null check (pass_rating between 0 and 3),
  serve_type          text check (serve_type in ('float', 'jump', 'topspin')),
  rotation            integer check (rotation between 1 and 6),
  created_at          timestamptz not null default now()
);

create index if not exists opp_passing_match_set_idx  on public.opponent_passing_events(match_id, set_number);
create index if not exists opp_passing_player_idx     on public.opponent_passing_events(opponent_player_id);
create index if not exists opp_passing_owner_idx      on public.opponent_passing_events(owner_user_id);


-- ─── 4. matches.opponent_team_id ─────────────────────────────────
-- Nullable FK so existing matches stay valid. Set when a coach links
-- a saved opponent profile during or before match setup.
alter table public.matches
  add column if not exists opponent_team_id uuid
    references public.opponent_teams(id) on delete set null;

create index if not exists matches_opp_team_idx
  on public.matches(opponent_team_id)
  where opponent_team_id is not null;


-- ─── 5. Helper: user_owns_opp_team ───────────────────────────────
-- SECURITY DEFINER so the RLS policy on opponent_players can check
-- whether the caller owns the parent team without triggering a
-- recursive RLS evaluation on opponent_teams.
create or replace function public.user_owns_opp_team(p_team_id uuid)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1 from public.opponent_teams
    where id = p_team_id
      and (
        owner_user_id = auth.uid()
        or (club_id is not null and public.user_is_club_member(club_id))
      )
  );
$$;
grant execute on function public.user_owns_opp_team(uuid) to authenticated;


-- ─── 6. RLS policies ─────────────────────────────────────────────

alter table public.opponent_teams          enable row level security;
alter table public.opponent_players        enable row level security;
alter table public.opponent_passing_events enable row level security;

-- opponent_teams: owner can do everything; club members can read; club
-- coaches (head/assistant) can write team profiles on behalf of the club.
drop policy if exists "opp_teams_owner_all"    on public.opponent_teams;
create policy "opp_teams_owner_all" on public.opponent_teams
  for all
  using  (auth.uid() = owner_user_id)
  with check (auth.uid() = owner_user_id);

drop policy if exists "opp_teams_club_select"  on public.opponent_teams;
create policy "opp_teams_club_select" on public.opponent_teams
  for select
  using (club_id is not null and public.user_is_club_member(club_id));

drop policy if exists "opp_teams_club_write"   on public.opponent_teams;
create policy "opp_teams_club_write" on public.opponent_teams
  for all
  using (
    club_id is not null
    and (
      public.user_is_club_member(club_id, 'head_coach')
      or public.user_is_club_member(club_id, 'assistant_coach')
    )
  )
  with check (
    club_id is not null
    and (
      public.user_is_club_member(club_id, 'head_coach')
      or public.user_is_club_member(club_id, 'assistant_coach')
    )
  );

-- opponent_players: access flows through team ownership (via SECURITY DEFINER helper).
drop policy if exists "opp_players_via_team" on public.opponent_players;
create policy "opp_players_via_team" on public.opponent_players
  for all
  using  (public.user_owns_opp_team(opponent_team_id))
  with check (public.user_owns_opp_team(opponent_team_id));

-- opponent_passing_events: owner-only (match-scoped; coach who logs the match owns the events).
drop policy if exists "opp_passing_owner_all" on public.opponent_passing_events;
create policy "opp_passing_owner_all" on public.opponent_passing_events
  for all
  using  (auth.uid() = owner_user_id)
  with check (auth.uid() = owner_user_id);


-- ─── 7. Career passing RPC ────────────────────────────────────────
-- Aggregates pass ratings for every player on an opponent team across
-- ALL matches they have ever appeared in — career scouting view.
-- SECURITY DEFINER so the query can join through opponent_teams to
-- verify access without the caller needing direct table grants.
create or replace function public.get_opp_team_career_passing(p_opp_team_id uuid)
returns table(
  player_id    uuid,
  player_name  text,
  jersey       integer,
  "position"   text,
  attempts     bigint,
  avg_rating   numeric,
  pass_rate    numeric,
  pct_0        numeric,
  pct_1        numeric,
  pct_2        numeric,
  pct_3        numeric
)
language sql stable security definer
set search_path = public
as $$
  select
    op.id                                                                              as player_id,
    op.name                                                                            as player_name,
    op.jersey_number                                                                   as jersey,
    op.primary_position                                                                as "position",
    count(e.id)                                                                        as attempts,
    round(avg(e.pass_rating)::numeric, 2)                                              as avg_rating,
    round(
      (sum(e.pass_rating)::numeric / nullif(count(e.id) * 3, 0)) * 100, 1
    )                                                                                  as pass_rate,
    round(count(e.id) filter (where e.pass_rating = 0)::numeric
          / nullif(count(e.id), 0) * 100, 1)                                          as pct_0,
    round(count(e.id) filter (where e.pass_rating = 1)::numeric
          / nullif(count(e.id), 0) * 100, 1)                                          as pct_1,
    round(count(e.id) filter (where e.pass_rating = 2)::numeric
          / nullif(count(e.id), 0) * 100, 1)                                          as pct_2,
    round(count(e.id) filter (where e.pass_rating = 3)::numeric
          / nullif(count(e.id), 0) * 100, 1)                                          as pct_3
  from public.opponent_players op
  left join public.opponent_passing_events e on e.opponent_player_id = op.id
  where op.opponent_team_id = p_opp_team_id
    and public.user_owns_opp_team(p_opp_team_id)
  group by op.id, op.name, op.jersey_number, op.primary_position
  order by attempts desc nulls last, avg_rating asc nulls last;
$$;
grant execute on function public.get_opp_team_career_passing(uuid) to authenticated;


commit;

-- ── Verify ────────────────────────────────────────────────────────
-- Tables created:
--   select table_name from information_schema.tables
--   where table_schema = 'public'
--   and table_name in ('opponent_teams','opponent_players','opponent_passing_events');
--
-- Column added to matches:
--   select column_name, data_type from information_schema.columns
--   where table_schema = 'public' and table_name = 'matches'
--   and column_name = 'opponent_team_id';
--
-- Helper function exists:
--   select proname from pg_proc where proname = 'user_owns_opp_team';
--
-- RPC exists:
--   select proname from pg_proc where proname = 'get_opp_team_career_passing';
