-- ═══════════════════════════════════════════════════════════════
-- FlowState v3 — Members panel RPC
-- Run AFTER flowstate-schema-v2-collaborators.sql.
-- Paste in Supabase → SQL Editor → New query → Run.
-- ═══════════════════════════════════════════════════════════════

-- Returns active members + pending invitations for a match.
-- SECURITY DEFINER bypasses RLS, but we explicitly check the caller is
-- a member before returning anything — so non-members get zero rows.
create or replace function public.get_match_members(p_match_id uuid)
returns table (
  user_id    uuid,
  email      text,
  role       text,
  added_at   timestamp with time zone,
  is_pending boolean
)
language plpgsql security definer as $$
begin
  -- Only members of this match can see its member list
  if not exists (
    select 1 from public.match_collaborators
    where match_id = p_match_id and user_id = auth.uid()
  ) then
    return;
  end if;

  return query
    select
      mc.user_id,
      u.email::text,
      mc.role,
      mc.added_at,
      false as is_pending
    from public.match_collaborators mc
    join auth.users u on u.id = mc.user_id
    where mc.match_id = p_match_id

    union all

    select
      null::uuid       as user_id,
      mi.email::text,
      mi.role,
      mi.created_at    as added_at,
      true             as is_pending
    from public.match_invitations mi
    where mi.match_id = p_match_id;
end;
$$;

grant execute on function public.get_match_members(uuid) to authenticated;
