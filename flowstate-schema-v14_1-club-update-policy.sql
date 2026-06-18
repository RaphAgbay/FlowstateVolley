-- ═══════════════════════════════════════════════════════════════
-- FlowState v14.1 — Missing club UPDATE / DELETE policies
--
-- v14 added clubs_member_select but no UPDATE or DELETE policy on
-- public.clubs. With RLS enabled and no matching policy, Postgres
-- silently rejects the write — the row count comes back as 0 with
-- NO error, which is why the admin's Suspend / Archive / Activate
-- buttons appeared to succeed (green toast) but nothing changed.
--
-- Fix: grant UPDATE + DELETE to any head_coach in the club. Since
-- the admin (raphagbay@gmail.com) is auto-seeded as head_coach in
-- every club via the v14 migration, this covers the admin case
-- without needing an "admin" role at the DB layer.
--
-- Safe to re-run. Idempotent.
--
-- Run AFTER flowstate-schema-v14-clubs.sql.
-- Paste in Supabase → SQL Editor → New query → Run.
-- ═══════════════════════════════════════════════════════════════

begin;

-- Head coaches can UPDATE their club's row (status, name, settings).
drop policy if exists "clubs_head_coach_update" on public.clubs;
create policy "clubs_head_coach_update" on public.clubs
  for update
  using      (public.user_is_club_member(id, 'head_coach'))
  with check (public.user_is_club_member(id, 'head_coach'));

-- Head coaches can DELETE the club entirely. Reserved for cleanup;
-- the admin will normally archive (status='archived') instead.
drop policy if exists "clubs_head_coach_delete" on public.clubs;
create policy "clubs_head_coach_delete" on public.clubs
  for delete
  using (public.user_is_club_member(id, 'head_coach'));

commit;

-- ── Verify ────────────────────────────────────────────────────────
-- All four policies on clubs should now exist:
--   select polname, polcmd from pg_policy
--   where polrelid = 'public.clubs'::regclass
--   order by polcmd;
-- Expected: clubs_member_select (r), clubs_head_coach_update (w),
--           clubs_head_coach_delete (d).
--
-- Smoke test: as admin, run
--   update public.clubs set status='suspended'
--   where slug='valor-volleyball-club' returning name, status;
-- Should return one row with status='suspended'. Don't forget to
-- flip it back to 'active' afterward!
