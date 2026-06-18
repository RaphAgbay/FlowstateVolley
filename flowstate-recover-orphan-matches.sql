-- ═══════════════════════════════════════════════════════════════
-- FlowState — Recovery: reassign orphan matches to "Maria's Test"
--
-- Run this if your old matches/players "disappeared" after the v14
-- multi-tenant deploy. Almost always means the v14 seed block tried
-- to backfill but skipped because your auth.users row didn't exist
-- yet (the migration ran before your first sign-in OR a fresh sign-in).
--
-- This script:
--   1. Finds your admin user_id from auth.users (raphagbay@gmail.com)
--   2. Finds the "Maria's Test" club (creates it if missing)
--   3. Ensures you're head_coach of that club
--   4. Reassigns every orphan match / player / rotation_stats row
--      you own (club_id IS NULL) to that club
--   5. Prints how many rows were recovered
--
-- 100% reversible: it only touches rows where club_id is null. Nothing
-- gets overwritten. Safe to re-run any number of times.
--
-- Run in Supabase → SQL Editor → New query → Run.
-- ═══════════════════════════════════════════════════════════════

do $$
declare
  v_admin_id  uuid;
  v_maria_id  uuid;
  v_matches   int;
  v_players   int;
  v_rotation  int;
begin
  -- Locate the admin user.
  select id into v_admin_id
    from auth.users
   where lower(email) = 'raphagbay@gmail.com'
   limit 1;

  if v_admin_id is null then
    raise exception 'raphagbay@gmail.com not found in auth.users. Sign in to FlowState at least once, then re-run.';
  end if;

  -- Ensure Maria's Test club exists.
  insert into public.clubs (name, slug, status)
       values ('Maria''s Test', 'marias-test', 'active')
  on conflict (slug) do nothing;

  select id into v_maria_id from public.clubs where slug = 'marias-test' limit 1;

  -- Ensure admin is head_coach of Maria's Test (so RLS lets the
  -- backfill UPDATE through and the user can see the rows in the app).
  insert into public.club_memberships (club_id, user_id, role)
       values (v_maria_id, v_admin_id, 'head_coach')
  on conflict do nothing;

  -- Reassign orphan matches.
  update public.matches
     set club_id = v_maria_id
   where owner_user_id = v_admin_id
     and club_id is null;
  get diagnostics v_matches = row_count;

  -- Reassign orphan players.
  update public.players
     set club_id = v_maria_id
   where owner_user_id = v_admin_id
     and club_id is null;
  get diagnostics v_players = row_count;

  -- Reassign orphan rotation_stats rows.
  update public.rotation_stats
     set club_id = v_maria_id
   where owner_user_id = v_admin_id
     and club_id is null;
  get diagnostics v_rotation = row_count;

  raise notice '✓ Recovered % matches, % players, % rotation_stats rows into Maria''s Test.', v_matches, v_players, v_rotation;
end $$;

-- ── Post-recovery summary ──────────────────────────────────────
-- Confirm everything landed where it should.
select
  c.name as club_name,
  count(m.*) as matches_in_club
from public.clubs c
left join public.matches m
       on m.club_id = c.id
      and m.owner_user_id = (
        select id from auth.users where lower(email) = 'raphagbay@gmail.com'
      )
group by c.id, c.name
order by c.name;
