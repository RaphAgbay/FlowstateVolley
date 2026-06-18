-- ═══════════════════════════════════════════════════════════════
-- FlowState v9 — Undo support
--
-- Adds what the client-side "Undo last point" button needs to safely
-- reverse a rally that had clinched a set, and to delete the rally row.
--
--   1. Make increment_sets_won() SYMMETRIC. v8 only INCREMENTED
--      matches.sets_won_* when a set transitioned to 'completed'. Undo
--      reopens that set (completed -> in_progress), so the trigger must
--      now also DECREMENT on the reverse transition (and on DELETE of a
--      completed set, for completeness). Without this, undoing a
--      set-winning point would leave Sets-Won over-counted.
--
--   2. Add a DELETE policy on public.rallies so the coach who logged a
--      rally (or the match owner) can delete it on undo. Under RLS a
--      missing DELETE policy = silent deny, which would leave orphaned
--      rally rows inflating the analytics counts.
--
-- Idempotent and safe to re-run. SECURITY DEFINER + pinned search_path
-- are retained from v8 so the matches UPDATE lands under RLS.
--
-- Run AFTER flowstate-schema-v8-sets-trigger-fix.sql.
-- Paste in Supabase → SQL Editor → New query → Run AS A SINGLE BLOCK.
-- ═══════════════════════════════════════════════════════════════

begin;

-- ── 1. Symmetric sets-won maintenance ──
-- Handles three cases on the sets table:
--   • INSERT/UPDATE into 'completed' (from non-completed) → +1   (as before)
--   • UPDATE out of 'completed' (the undo: completed → in_progress) → −1
--   • DELETE of a 'completed' row → −1                            (defensive)
-- greatest(x-1, 0) guards against ever going negative.
create or replace function public.increment_sets_won()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- DELETE of a completed set → decrement from OLD scores
  if tg_op = 'DELETE' then
    if old.status = 'completed' then
      if old.our_score > old.their_score then
        update public.matches set sets_won_us = greatest(sets_won_us - 1, 0) where id = old.match_id;
      elsif old.their_score > old.our_score then
        update public.matches set sets_won_them = greatest(sets_won_them - 1, 0) where id = old.match_id;
      end if;
    end if;
    return old;
  end if;

  -- Transition INTO completed → increment
  if new.status = 'completed'
     and (tg_op = 'INSERT' or old.status is distinct from 'completed') then
    if new.our_score > new.their_score then
      update public.matches set sets_won_us = sets_won_us + 1 where id = new.match_id;
    elsif new.their_score > new.our_score then
      update public.matches set sets_won_them = sets_won_them + 1 where id = new.match_id;
    end if;

  -- Transition OUT of completed (the undo) → decrement using OLD scores
  elsif tg_op = 'UPDATE'
        and old.status = 'completed'
        and new.status is distinct from 'completed' then
    if old.our_score > old.their_score then
      update public.matches set sets_won_us = greatest(sets_won_us - 1, 0) where id = old.match_id;
    elsif old.their_score > old.our_score then
      update public.matches set sets_won_them = greatest(sets_won_them - 1, 0) where id = old.match_id;
    end if;
  end if;

  return new;
end;
$$;

-- The existing AFTER INSERT / AFTER UPDATE triggers (sets_increment_won_insert /
-- _update) call this function by name, so the rewrite above rebinds them
-- automatically. Add the missing AFTER DELETE trigger for the DELETE branch.
drop trigger if exists sets_decrement_won_delete on public.sets;
create trigger sets_decrement_won_delete
  after delete on public.sets
  for each row execute function public.increment_sets_won();

-- ── 2. Allow deleting a rally on undo ──
-- The logger of the rally (owner_user_id = the inserting user) OR the match
-- owner may delete it. Avoids referencing match_collaborators (which caused
-- recursion in earlier policies) while still covering the real undo cases.
drop policy if exists rallies_undo_delete on public.rallies;
create policy rallies_undo_delete on public.rallies
  for delete
  using (
    owner_user_id = auth.uid()
    or exists (
      select 1 from public.matches m
      where m.id = rallies.match_id
        and m.owner_user_id = auth.uid()
    )
  );

commit;

-- ── Verify ──
-- 1) Function still SECURITY DEFINER:
--   select proname, prosecdef from pg_proc where proname = 'increment_sets_won';
-- 2) Three triggers should now exist on public.sets (insert, update, delete):
--   select tgname from pg_trigger where tgrelid = 'public.sets'::regclass and not tgisinternal;
-- 3) Delete policy present:
--   select polname, polcmd from pg_policy where polrelid = 'public.rallies'::regclass;
-- 4) End-to-end: win a set (sets_won_us +1), then in the app tap Undo on the
--    set-won banner — sets_won_us should drop back down by 1.
