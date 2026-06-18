-- ═══════════════════════════════════════════════════════════════
-- FlowState v14.3 — Missing club_memberships write policies
--
-- BUG: v14 enabled RLS on public.club_memberships and only added a
-- SELECT policy. INSERT / UPDATE / DELETE had no matching policy,
-- which under Postgres RLS means "silently rejected" — the operation
-- returns 0 rows affected with NO error. That's why "Remove" in the
-- admin member list appeared to succeed (green toast) but the row
-- stayed put.
--
-- Same root cause as v14.1 (clubs update policy) and v14.2 (invite
-- select policy). I'm building a mental checklist for next time:
-- whenever RLS gets enabled on a table, every write verb that the
-- app uses needs its own policy.
--
-- FIX: head coaches can INSERT, UPDATE, and DELETE memberships within
-- clubs they're a head coach of. Plus a self-delete carve-out so a
-- non-head-coach member can remove themselves (the "Leave club"
-- workflow — not exposed in UI yet but reserved for v15).
--
-- The SECURITY DEFINER RPCs (resolve_my_pending_invites,
-- admin_create_club) bypass RLS already, so seed paths keep working
-- regardless.
--
-- Idempotent. Safe to re-run.
--
-- Run AFTER flowstate-schema-v14-clubs.sql.
-- Paste in Supabase → SQL Editor → New query → Run.
-- ═══════════════════════════════════════════════════════════════

begin;

-- INSERT: head coach can add memberships to their club. Mostly defensive
-- — the production path uses pending_club_invites + resolve_my_pending_invites
-- RPC — but lets future admin features write directly if needed.
drop policy if exists "club_memberships_head_coach_insert" on public.club_memberships;
create policy "club_memberships_head_coach_insert" on public.club_memberships
  for insert
  with check (public.user_is_club_member(club_id, 'head_coach'));

-- UPDATE: head coach can change a member's role (promote assistant → head, etc.).
drop policy if exists "club_memberships_head_coach_update" on public.club_memberships;
create policy "club_memberships_head_coach_update" on public.club_memberships
  for update
  using      (public.user_is_club_member(club_id, 'head_coach'))
  with check (public.user_is_club_member(club_id, 'head_coach'));

-- DELETE: head coach can remove anyone from the club (the primary fix);
-- additionally, any member can remove themselves (for a future "leave"
-- workflow). user_id = auth.uid() covers the self-leave case.
drop policy if exists "club_memberships_delete" on public.club_memberships;
create policy "club_memberships_delete" on public.club_memberships
  for delete
  using (
    public.user_is_club_member(club_id, 'head_coach')
    or user_id = auth.uid()
  );

commit;

-- ── Verify ────────────────────────────────────────────────────────
-- 1) Four policies on club_memberships now: 1 select + 3 writes.
--   select polname, polcmd from pg_policy
--   where polrelid = 'public.club_memberships'::regclass
--   order by polcmd;
--
-- 2) Smoke test as admin (raphagbay@gmail.com), via SQL editor:
--   -- pick a row to nuke
--   select club_id, user_id from public.club_memberships limit 1;
--   -- attempt delete (replace UUIDs) — should return one row
--   delete from public.club_memberships
--   where club_id = 'xxx' and user_id = 'yyy' returning *;
--
-- 3) End-to-end: open admin → Manage on Valor → Remove on a member.
--   Toast should now say "Member removed" AND the row should disappear
--   on next renderAdminMembersList().
