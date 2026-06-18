-- ═══════════════════════════════════════════════════════════════
-- FlowState v8 — Fix Sets Won not updating (which also fixes the
--                inverted Win/Loss record).
--
-- ROOT CAUSE: the v6 increment_sets_won() trigger function ran with
-- the privileges of the INVOKING user (the default, SECURITY INVOKER).
-- When a client marks a sets row 'completed', the trigger tries to
-- UPDATE public.matches — but under Row-Level Security that UPDATE is
-- silently denied (no matching matches UPDATE policy for the invoker),
-- so matches.sets_won_us / sets_won_them never increment.
--
-- Because every match's sets_won_us stayed at 0, the record logic
-- ( wins = count(sets_won_us > sets_won_them) ) counted ZERO wins,
-- rendering "0–23" instead of "23–0". So this single fix repairs BOTH
-- the Sets-Won bug and the inverted-Record bug.
--
-- THE FIX:
--   1. Recreate the function WITH SECURITY DEFINER so it runs with the
--      function owner's privileges and can update matches under RLS.
--   2. Backfill: recompute sets_won_us / sets_won_them from the
--      authoritative sets table for every existing match.
--
-- Run AFTER flowstate-schema-v7-rally-update-policy.sql.
-- Paste in Supabase → SQL Editor → New query → Run AS A SINGLE BLOCK.
-- ═══════════════════════════════════════════════════════════════

begin;

-- ── 1. Recreate the trigger function WITH SECURITY DEFINER ──
-- SECURITY DEFINER → the function executes as its owner (the role that
-- created it, normally the table owner / postgres), bypassing the
-- invoker's RLS so the UPDATE on matches actually lands.
-- SET search_path pins schema resolution (required hardening for any
-- SECURITY DEFINER function).
-- The existing sets_increment_won_insert / _update triggers reference
-- this function by name, so CREATE OR REPLACE rebinds them automatically.
create or replace function public.increment_sets_won()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- Only fire on the in_progress → completed transition
  -- (not on already-completed re-saves, which would double-count).
  if new.status = 'completed'
     and (tg_op = 'INSERT' or old.status is distinct from 'completed') then
    if new.our_score > new.their_score then
      update public.matches set sets_won_us = sets_won_us + 1 where id = new.match_id;
    elsif new.their_score > new.our_score then
      update public.matches set sets_won_them = sets_won_them + 1 where id = new.match_id;
    end if;
  end if;
  return new;
end;
$$;

-- ── 2. Backfill existing matches from the authoritative sets table ──
-- This is an ABSOLUTE recompute (= COUNT), not an increment, so it is
-- idempotent and self-correcting: it overwrites any wrong/zero values
-- that accumulated while the trigger was silently failing. Running it
-- again later is always safe.
update public.matches m set
  sets_won_us = (
    select count(*) from public.sets s
    where s.match_id = m.id
      and s.status = 'completed'
      and s.our_score > s.their_score
  ),
  sets_won_them = (
    select count(*) from public.sets s
    where s.match_id = m.id
      and s.status = 'completed'
      and s.their_score > s.our_score
  );

commit;

-- ── Verify ──
-- 1) Function should now report security_definer = true:
--   select proname, prosecdef from pg_proc where proname = 'increment_sets_won';
--
-- 2) Spot-check a match you know the outcome of — sets_won_us should be
--    the number of sets you actually won:
--   select id, sets_won_us, sets_won_them from public.matches order by created_at desc limit 10;
--
-- 3) The Dashboard "Record" KPI should now read wins-first (e.g. 23–0).
