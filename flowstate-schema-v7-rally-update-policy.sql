-- ═══════════════════════════════════════════════════════════════
-- FlowState v7 — Add the missing UPDATE policy on rallies
--
-- ROOT CAUSE: the rallies table had RLS policies for SELECT and INSERT
-- but NONE for UPDATE. With RLS enabled, an operation with no matching
-- policy is denied silently (0 rows affected, no error). That blocked
-- every stat-tag update (stat_type / stat_team) from ever persisting.
--
-- Run in Supabase → SQL Editor → New query → Run.
-- ═══════════════════════════════════════════════════════════════

drop policy if exists "rallies_collab_update" on public.rallies;

create policy "rallies_collab_update" on public.rallies
  for update
  using (
    exists (
      select 1 from public.match_collaborators
      where match_id = rallies.match_id
        and user_id  = auth.uid()
        and role in ('owner', 'editor')
    )
  )
  with check (
    exists (
      select 1 from public.match_collaborators
      where match_id = rallies.match_id
        and user_id  = auth.uid()
        and role in ('owner', 'editor')
    )
  );

-- Verify the policy now exists:
--   select policyname, cmd from pg_policies
--   where tablename = 'rallies' order by cmd;
-- Expect to see rows for: SELECT, INSERT, UPDATE
