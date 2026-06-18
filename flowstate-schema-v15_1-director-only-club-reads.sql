-- ═══════════════════════════════════════════════════════════════
-- FlowState v15.1 — Narrow club-wide reads to directors (+ admin)
--
-- v15 granted SELECT on derived tables (rallies, sets, *_match_stats,
-- match_summaries, etc.) to ANY club member. That's too generous —
-- the product calls for head coaches to see only their OWN matches,
-- while directors see every match in the club. v15.1 narrows the
-- club_select policies to require role = 'director'.
--
-- Head coaches and assistant coaches still see their own data via
-- the LEGACY owner_user_id-based policies (matches_collab_select etc.
-- from v2), which stay in place. Per-match sharing via the existing
-- match_collaborators mechanism also still works for case-by-case
-- collaboration between two coaches.
--
-- Admin escape hatch:
--   The admin account (raphagbay@gmail.com) is seeded as head_coach
--   in all clubs — not director — so a strict director-only policy
--   would lock them out of cross-coach data. The new is_admin()
--   helper checks the JWT email against the platform admin allowlist
--   and returns true regardless of role. All director-only policies
--   below OR-include this check so the admin retains full visibility.
--
-- Tables narrowed (8 derived + matches itself = 9):
--   • matches             (replaces v14's matches_club_select)
--   • rallies, sets       (replaces v15)
--   • team_match_stats, player_match_stats
--   • match_summaries, momentum_snapshots, rally_events, match_players
--
-- Tables intentionally NOT narrowed:
--   • players             — shared roster within a club; head coaches
--                            need to see/manage the full club roster.
--   • clubs               — needed for the topbar club chip; visibility
--                            is via membership, not role.
--   • club_memberships    — same.
--   • rotation_stats      — season-level aggregate; not match-specific.
--
-- Idempotent. Safe to re-run.
--
-- Run AFTER flowstate-schema-v15-club-wide-reads.sql.
-- Paste in Supabase → SQL Editor → New query → Run AS A SINGLE BLOCK.
-- ═══════════════════════════════════════════════════════════════

begin;

-- ─── Helper: is the caller the platform admin? ─────────────────────
-- Reads from the JWT email claim — no auth.users table access needed,
-- which sidesteps the same RLS-on-auth.users gotcha that hit v14.1.
-- Keep this allowlist in sync with ADMIN_EMAILS in the HTML and the
-- admin_create_club allowlist.
create or replace function public.is_admin()
returns boolean
language sql stable
security definer
set search_path = public
as $$
  select coalesce(lower(auth.jwt() ->> 'email') = 'raphagbay@gmail.com', false);
$$;
grant execute on function public.is_admin() to authenticated;


-- ─── matches ───────────────────────────────────────────────────────
-- v14's matches_club_select gave SELECT to any club member. Now
-- restricted to director-role or admin. Head coaches fall back to
-- the existing matches_collab_select policy (owner-based) for their
-- own matches.
drop policy if exists "matches_club_select" on public.matches;
create policy "matches_club_select" on public.matches
  for select using (
    public.is_admin()
    or (club_id is not null and public.user_is_club_member(club_id, 'director'))
  );


-- ─── rallies ───────────────────────────────────────────────────────
drop policy if exists "rallies_club_select" on public.rallies;
create policy "rallies_club_select" on public.rallies
  for select using (
    public.is_admin()
    or exists (
      select 1 from public.matches m
      where m.id = rallies.match_id
        and m.club_id is not null
        and public.user_is_club_member(m.club_id, 'director')
    )
  );


-- ─── sets ──────────────────────────────────────────────────────────
drop policy if exists "sets_club_select" on public.sets;
create policy "sets_club_select" on public.sets
  for select using (
    public.is_admin()
    or exists (
      select 1 from public.matches m
      where m.id = sets.match_id
        and m.club_id is not null
        and public.user_is_club_member(m.club_id, 'director')
    )
  );


-- ─── team_match_stats ──────────────────────────────────────────────
drop policy if exists "team_match_stats_club_select" on public.team_match_stats;
create policy "team_match_stats_club_select" on public.team_match_stats
  for select using (
    public.is_admin()
    or exists (
      select 1 from public.matches m
      where m.id = team_match_stats.match_id
        and m.club_id is not null
        and public.user_is_club_member(m.club_id, 'director')
    )
  );


-- ─── player_match_stats ────────────────────────────────────────────
drop policy if exists "player_match_stats_club_select" on public.player_match_stats;
create policy "player_match_stats_club_select" on public.player_match_stats
  for select using (
    public.is_admin()
    or exists (
      select 1 from public.matches m
      where m.id = player_match_stats.match_id
        and m.club_id is not null
        and public.user_is_club_member(m.club_id, 'director')
    )
  );


-- ─── match_summaries ───────────────────────────────────────────────
drop policy if exists "match_summaries_club_select" on public.match_summaries;
create policy "match_summaries_club_select" on public.match_summaries
  for select using (
    public.is_admin()
    or exists (
      select 1 from public.matches m
      where m.id = match_summaries.match_id
        and m.club_id is not null
        and public.user_is_club_member(m.club_id, 'director')
    )
  );


-- ─── momentum_snapshots ────────────────────────────────────────────
drop policy if exists "momentum_snapshots_club_select" on public.momentum_snapshots;
create policy "momentum_snapshots_club_select" on public.momentum_snapshots
  for select using (
    public.is_admin()
    or exists (
      select 1 from public.matches m
      where m.id = momentum_snapshots.match_id
        and m.club_id is not null
        and public.user_is_club_member(m.club_id, 'director')
    )
  );


-- ─── rally_events ──────────────────────────────────────────────────
drop policy if exists "rally_events_club_select" on public.rally_events;
create policy "rally_events_club_select" on public.rally_events
  for select using (
    public.is_admin()
    or exists (
      select 1 from public.matches m
      where m.id = rally_events.match_id
        and m.club_id is not null
        and public.user_is_club_member(m.club_id, 'director')
    )
  );


-- ─── match_players ─────────────────────────────────────────────────
drop policy if exists "match_players_club_select" on public.match_players;
create policy "match_players_club_select" on public.match_players
  for select using (
    public.is_admin()
    or exists (
      select 1 from public.matches m
      where m.id = match_players.match_id
        and m.club_id is not null
        and public.user_is_club_member(m.club_id, 'director')
    )
  );


commit;

-- ── Verify ────────────────────────────────────────────────────────
-- 1) is_admin() works for the admin:
--   set role authenticated; -- simulate end-user role
--   select public.is_admin();  -- returns true when JWT email matches
--   reset role;
--
-- 2) End-to-end behavior:
--   As HEAD COACH (not admin, not director): sign in, open Match
--   history → see ONLY matches you logged (your own owner_user_id).
--   As DIRECTOR: sign in, open Director Dashboard → see EVERY match
--   logged by EVERY coach in the club.
--   As ADMIN (raphagbay@gmail.com): full visibility regardless of
--   which club is currently selected.
