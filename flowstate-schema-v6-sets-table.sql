-- ═══════════════════════════════════════════════════════════════
-- FlowState v6 — Normalize sets into a dedicated table
-- Run AFTER flowstate-schema-v5-stats.sql.
-- Paste in Supabase → SQL Editor → New query → Run AS A SINGLE BLOCK.
-- The whole migration is wrapped in a transaction so partial failure rolls back.
-- ═══════════════════════════════════════════════════════════════

begin;

-- ── 1. Create the sets table ──
create table if not exists public.sets (
  id           uuid primary key default uuid_generate_v4(),
  match_id     uuid not null references public.matches(id) on delete cascade,
  set_number   int  not null check (set_number between 1 and 5),
  our_score    int  not null default 0,
  their_score  int  not null default 0,
  winner       text check (winner in ('us', 'them')),
  status       text not null default 'in_progress' check (status in ('in_progress', 'completed')),
  started_at   timestamp with time zone default now(),
  finished_at  timestamp with time zone,
  unique (match_id, set_number)
);
create index if not exists sets_match_idx on public.sets(match_id);
create index if not exists sets_status_idx on public.sets(match_id, status);

-- ── 2. RLS on sets table — mirror the rallies/match collaborator policy ──
alter table public.sets enable row level security;

drop policy if exists "sets_collab_select" on public.sets;
create policy "sets_collab_select" on public.sets
  for select using (
    exists (
      select 1 from public.match_collaborators
      where match_id = sets.match_id and user_id = auth.uid()
    )
  );

drop policy if exists "sets_collab_modify" on public.sets;
create policy "sets_collab_modify" on public.sets
  for all using (
    exists (
      select 1 from public.match_collaborators
      where match_id = sets.match_id and user_id = auth.uid()
      and role in ('owner', 'editor')
    )
  ) with check (
    exists (
      select 1 from public.match_collaborators
      where match_id = sets.match_id and user_id = auth.uid()
      and role in ('owner', 'editor')
    )
  );

-- ── 3. Add set_id to rallies (nullable for now — will be NOT NULL after backfill) ──
alter table public.rallies
  add column if not exists set_id uuid references public.sets(id) on delete restrict;

-- ── 4. Backfill: one sets row per (match_id, set_number) referenced by any rally ──
-- Insert as 'in_progress' first; the next step promotes those that appear in
-- completed_sets JSONB to 'completed'. Order matters because the triggers
-- in step 7 don't exist yet — these inserts/updates do NOT fire any trigger,
-- so matches.sets_won_us/them is unaffected.
insert into public.sets (match_id, set_number, status)
select distinct r.match_id, r.set_number, 'in_progress'
from public.rallies r
where not exists (
  select 1 from public.sets s
  where s.match_id = r.match_id and s.set_number = r.set_number
);

-- Some matches may have completed sets in completed_sets JSONB but zero rallies
-- recorded for that set (edge case). Also seed those.
insert into public.sets (match_id, set_number, status)
select m.id,
       (cs->>'setNumber')::int,
       'in_progress'
from public.matches m,
     jsonb_array_elements(coalesce(m.completed_sets, '[]'::jsonb)) cs
where not exists (
  select 1 from public.sets s
  where s.match_id = m.id
  and s.set_number = (cs->>'setNumber')::int
);

-- ── 5. Promote sets that appear in completed_sets JSONB to 'completed' ──
update public.sets s
set
  our_score   = (cs.elem->>'ourScore')::int,
  their_score = (cs.elem->>'theirScore')::int,
  winner      = cs.elem->>'winner',
  status      = 'completed',
  finished_at = now()
from (
  select m.id as match_id, jsonb_array_elements(m.completed_sets) as elem
  from public.matches m
  where jsonb_array_length(coalesce(m.completed_sets, '[]'::jsonb)) > 0
) cs
where s.match_id   = cs.match_id
  and s.set_number = (cs.elem->>'setNumber')::int;

-- ── 6. Backfill rallies.set_id from the (match_id, set_number) coordinate ──
update public.rallies r
set set_id = s.id
from public.sets s
where r.set_id is null
  and r.match_id   = s.match_id
  and r.set_number = s.set_number;

-- Safety gate: if anything is still NULL the constraint addition below would fail.
-- Raise immediately with a clear message so this whole transaction rolls back.
do $$
declare orphan_count int;
begin
  select count(*) into orphan_count from public.rallies where set_id is null;
  if orphan_count > 0 then
    raise exception 'Backfill incomplete: % rallies still have NULL set_id. Migration aborted.', orphan_count;
  end if;
end $$;

-- ── 7. Make set_id NOT NULL (every rally must belong to a valid set) ──
alter table public.rallies alter column set_id set not null;

-- ── 8. Trigger: increment matches.sets_won_us/them when a set is marked completed ──
create or replace function public.increment_sets_won()
returns trigger language plpgsql as $$
begin
  -- Only fire on the in_progress → completed transition (not on already-completed re-saves)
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

drop trigger if exists sets_increment_won_update on public.sets;
create trigger sets_increment_won_update
  after update on public.sets
  for each row execute function public.increment_sets_won();

drop trigger if exists sets_increment_won_insert on public.sets;
create trigger sets_increment_won_insert
  after insert on public.sets
  for each row execute function public.increment_sets_won();

-- ── 9. Enable Realtime on sets so multi-device sync can observe transitions ──
-- Idempotent: only adds the table if it isn't already a member of the publication
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'sets'
  ) then
    alter publication supabase_realtime add table public.sets;
  end if;
end $$;

commit;
