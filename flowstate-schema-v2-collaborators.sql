-- ═══════════════════════════════════════════════════════════════
-- FlowState v2 — Match collaboration (multi-coach shared matches)
-- Run AFTER flowstate-schema.sql is in place.
-- Paste in Supabase → SQL Editor → New query → Run.
-- ═══════════════════════════════════════════════════════════════

-- ── 1. Tables ──

-- Active collaborators (linked to a real auth.users row)
create table if not exists public.match_collaborators (
  match_id  uuid not null references public.matches(id) on delete cascade,
  user_id   uuid not null references auth.users(id) on delete cascade,
  role      text not null default 'editor' check (role in ('owner', 'editor')),
  added_at  timestamp with time zone default now(),
  primary key (match_id, user_id)
);
create index if not exists match_collab_user_idx on public.match_collaborators(user_id);

-- Pending email invitations (claimed when invitee signs in)
-- Email is always stored lowercase; the JS layer normalises before insert.
create table if not exists public.match_invitations (
  id          uuid primary key default uuid_generate_v4(),
  match_id    uuid not null references public.matches(id) on delete cascade,
  email       text not null,
  role        text not null default 'editor' check (role in ('owner', 'editor')),
  invited_by  uuid references auth.users(id),
  created_at  timestamp with time zone default now(),
  unique (match_id, email)
);
create index if not exists match_inv_email_idx on public.match_invitations(email);

-- ── 2. Auto-add the match creator as the owner-collaborator ──
create or replace function public.add_owner_as_collaborator()
returns trigger language plpgsql security definer as $$
begin
  insert into public.match_collaborators (match_id, user_id, role)
  values (new.id, new.owner_user_id, 'owner')
  on conflict do nothing;
  return new;
end;
$$;

drop trigger if exists matches_add_owner_collaborator on public.matches;
create trigger matches_add_owner_collaborator
  after insert on public.matches
  for each row execute function public.add_owner_as_collaborator();

-- Backfill: existing matches need their owners added too
insert into public.match_collaborators (match_id, user_id, role)
select id, owner_user_id, 'owner'
from public.matches
on conflict do nothing;

-- ── 3. RLS on matches: owners + collaborators ──
drop policy if exists "matches_self_all"        on public.matches;
drop policy if exists "matches_collab_select"   on public.matches;
drop policy if exists "matches_collab_insert"   on public.matches;
drop policy if exists "matches_collab_update"   on public.matches;
drop policy if exists "matches_collab_delete"   on public.matches;

create policy "matches_collab_select" on public.matches
  for select using (
    auth.uid() = owner_user_id
    or exists (
      select 1 from public.match_collaborators
      where match_id = matches.id and user_id = auth.uid()
    )
  );

create policy "matches_collab_insert" on public.matches
  for insert with check (auth.uid() = owner_user_id);

create policy "matches_collab_update" on public.matches
  for update using (
    auth.uid() = owner_user_id
    or exists (
      select 1 from public.match_collaborators
      where match_id = matches.id and user_id = auth.uid()
      and role in ('owner', 'editor')
    )
  );

create policy "matches_collab_delete" on public.matches
  for delete using (auth.uid() = owner_user_id);

-- ── 4. RLS on rallies: anyone in the match can read; editors can write ──
drop policy if exists "rallies_self_all"      on public.rallies;
drop policy if exists "rallies_collab_select" on public.rallies;
drop policy if exists "rallies_collab_insert" on public.rallies;

create policy "rallies_collab_select" on public.rallies
  for select using (
    exists (
      select 1 from public.match_collaborators
      where match_id = rallies.match_id and user_id = auth.uid()
    )
  );

create policy "rallies_collab_insert" on public.rallies
  for insert with check (
    exists (
      select 1 from public.match_collaborators
      where match_id = rallies.match_id and user_id = auth.uid()
      and role in ('owner', 'editor')
    )
  );

-- ── 5. RLS on match_collaborators ──
alter table public.match_collaborators enable row level security;

drop policy if exists "mc_select" on public.match_collaborators;
drop policy if exists "mc_insert" on public.match_collaborators;
drop policy if exists "mc_delete" on public.match_collaborators;

-- See your own membership rows. (Non-recursive — referencing the same table
-- inside its own policy causes "infinite recursion detected".)
-- To list ALL members of a shared match, use a SECURITY DEFINER RPC instead.
create policy "mc_select" on public.match_collaborators
  for select using (user_id = auth.uid());

-- Only owner can add collaborators
create policy "mc_insert" on public.match_collaborators
  for insert with check (
    exists (
      select 1 from public.matches
      where id = match_collaborators.match_id and owner_user_id = auth.uid()
    )
  );

-- Owner can remove anyone, users can remove themselves
create policy "mc_delete" on public.match_collaborators
  for delete using (
    user_id = auth.uid()
    or exists (
      select 1 from public.matches
      where id = match_collaborators.match_id and owner_user_id = auth.uid()
    )
  );

-- ── 6. RLS on match_invitations ──
alter table public.match_invitations enable row level security;

drop policy if exists "inv_select" on public.match_invitations;
drop policy if exists "inv_insert" on public.match_invitations;
drop policy if exists "inv_delete" on public.match_invitations;

-- See invitations addressed to you, OR for matches you own
create policy "inv_select" on public.match_invitations
  for select using (
    lower(email) = lower(coalesce(auth.jwt() ->> 'email', ''))
    or exists (
      select 1 from public.matches
      where id = match_invitations.match_id and owner_user_id = auth.uid()
    )
  );

-- Only match owners can send invites
create policy "inv_insert" on public.match_invitations
  for insert with check (
    exists (
      select 1 from public.matches
      where id = match_invitations.match_id and owner_user_id = auth.uid()
    )
  );

-- Invitee can accept (delete after claim), owner can cancel
create policy "inv_delete" on public.match_invitations
  for delete using (
    lower(email) = lower(coalesce(auth.jwt() ->> 'email', ''))
    or exists (
      select 1 from public.matches
      where id = match_invitations.match_id and owner_user_id = auth.uid()
    )
  );

-- ── 7. RPC: claim every pending invitation for the current user's email ──
create or replace function public.claim_my_invitations()
returns int language plpgsql security definer as $$
declare
  current_email text;
  claimed_count int := 0;
begin
  select email into current_email from auth.users where id = auth.uid();
  if current_email is null then
    return 0;
  end if;

  insert into public.match_collaborators (match_id, user_id, role)
  select inv.match_id, auth.uid(), inv.role
  from public.match_invitations inv
  where lower(inv.email) = lower(current_email)
  on conflict do nothing;

  delete from public.match_invitations
  where lower(email) = lower(current_email);
  get diagnostics claimed_count = row_count;
  return claimed_count;
end;
$$;

grant execute on function public.claim_my_invitations() to authenticated;

-- ── 8. Add owner email to matches for display (denormalised) ──
alter table public.matches add column if not exists owner_email text;

create or replace function public.set_match_owner_email()
returns trigger language plpgsql security definer as $$
begin
  if new.owner_email is null then
    select email into new.owner_email from auth.users where id = new.owner_user_id;
  end if;
  return new;
end;
$$;

drop trigger if exists matches_set_owner_email on public.matches;
create trigger matches_set_owner_email
  before insert on public.matches
  for each row execute function public.set_match_owner_email();

-- Backfill owner_email for existing matches
update public.matches m
set owner_email = u.email
from auth.users u
where m.owner_user_id = u.id and m.owner_email is null;

-- ── 9. Realtime — subscribe to collaborator changes too ──
alter publication supabase_realtime add table public.match_collaborators;

-- Done. Verify with:
--   select * from public.match_collaborators;
--   select * from public.match_invitations;
