-- ═══════════════════════════════════════════════════════════════
-- FlowState v14.2 — Fix "permission denied for table users" on invites
--
-- BUG: v14's pending_invites_email_select policy looked up the current
-- user's email with a scalar subquery against auth.users:
--
--   lower(email) = lower((select email from auth.users where id = auth.uid()))
--
-- The `authenticated` role doesn't have SELECT on auth.users — that
-- table is owned by Supabase Auth. The subquery fires whenever the
-- policy is evaluated (including the implicit SELECT triggered by
-- .insert(...).select()) and throws "permission denied for table users",
-- which surfaces in the app as "Invite failed: permission denied for
-- table users."
--
-- FIX: read the email from the JWT claim — auth.jwt() ->> 'email'.
-- This is Supabase's recommended pattern for the same use case. The
-- JWT is already in the request context, no table access needed.
-- Same semantics: invitee can see invites addressed to their email.
--
-- The other branch (user_is_club_member, head_coach) stays as is —
-- it uses our SECURITY DEFINER helper which already has the right grants.
--
-- Idempotent. Safe to re-run.
--
-- Run AFTER flowstate-schema-v14-clubs.sql.
-- Paste in Supabase → SQL Editor → New query → Run.
-- ═══════════════════════════════════════════════════════════════

begin;

drop policy if exists "pending_invites_email_select" on public.pending_club_invites;
create policy "pending_invites_email_select" on public.pending_club_invites
  for select
  using (
    lower(email) = lower(coalesce(auth.jwt() ->> 'email', ''))
    or public.user_is_club_member(club_id, 'head_coach')
  );

commit;

-- ── Verify ────────────────────────────────────────────────────────
-- 1) The policy now uses auth.jwt(), not a subquery on auth.users:
--   select pg_get_expr(polqual, polrelid) as using_expr
--   from pg_policy
--   where polrelid = 'public.pending_club_invites'::regclass
--     and polname = 'pending_invites_email_select';
-- Expected output should contain "auth.jwt()" and NOT "auth.users".
--
-- 2) End-to-end test:
--   Sign in as admin → Manage clubs → Manage on Valor → add a coach
--   by email → tap Add. The toast should now say "Invite saved for X"
--   instead of "Invite failed: permission denied for table users".
