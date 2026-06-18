-- ═══════════════════════════════════════════════════════════════
-- FlowState — Postgres schema for Path B (Supabase)
-- Run this in Supabase SQL Editor → New query → paste → Run.
-- ═══════════════════════════════════════════════════════════════

-- Extension for UUIDs (likely already enabled, safe to re-run)
create extension if not exists "uuid-ossp";

-- ═══════════════════════════════════════════════════════════════
-- profiles: 1 row per signed-in user. Auto-created on first sign-in.
-- ═══════════════════════════════════════════════════════════════
create table if not exists public.profiles (
  user_id           uuid primary key references auth.users(id) on delete cascade,
  display_name      text,
  team_name         text,
  created_at        timestamp with time zone default now()
);

-- Auto-create a profile row when a new auth user is inserted.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer as $$
begin
  insert into public.profiles (user_id, display_name)
  values (new.id, new.raw_user_meta_data->>'full_name');
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ═══════════════════════════════════════════════════════════════
-- matches: one row per match
-- ═══════════════════════════════════════════════════════════════
create table if not exists public.matches (
  id                uuid primary key default uuid_generate_v4(),
  owner_user_id     uuid not null references auth.users(id) on delete cascade,
  our_team          text not null,
  opponent_team     text not null,
  match_date        date not null default current_date,
  best_of           int not null default 5 check (best_of in (3, 5)),
  status            text not null default 'in_progress'
                    check (status in ('in_progress', 'completed', 'archived')),
  sets_won_us       int not null default 0,
  sets_won_them     int not null default 0,
  current_set_number int not null default 1,
  current_set_our_score   int not null default 0,
  current_set_their_score int not null default 0,
  current_momentum  numeric not null default 50,
  current_serving   text not null default 'us' check (current_serving in ('us', 'them')),
  current_rotation  int not null default 1 check (current_rotation between 1 and 6),
  completed_sets    jsonb not null default '[]',
  created_at        timestamp with time zone default now(),
  updated_at        timestamp with time zone default now(),
  finished_at       timestamp with time zone
);

create index if not exists matches_owner_idx on public.matches(owner_user_id, created_at desc);
create index if not exists matches_status_idx on public.matches(owner_user_id, status);

-- ═══════════════════════════════════════════════════════════════
-- rallies: one row per logged rally
-- ═══════════════════════════════════════════════════════════════
create table if not exists public.rallies (
  id                uuid primary key default uuid_generate_v4(),
  match_id          uuid not null references public.matches(id) on delete cascade,
  owner_user_id     uuid not null references auth.users(id) on delete cascade,
  set_number        int not null,
  rally_number      int not null,
  winner            text not null check (winner in ('us', 'them')),
  our_score_after   int not null,
  their_score_after int not null,
  rotation          int not null check (rotation between 1 and 6),
  tags              text[] not null default '{}',
  momentum_before   numeric not null,
  momentum_after    numeric not null,
  momentum_delta    numeric not null,
  momentum_reason   text,
  components        jsonb,
  created_at        timestamp with time zone default now()
);

create index if not exists rallies_match_idx on public.rallies(match_id, set_number, rally_number);

-- ═══════════════════════════════════════════════════════════════
-- rotation_stats: season-wide rotation tracking per user
-- ═══════════════════════════════════════════════════════════════
create table if not exists public.rotation_stats (
  owner_user_id     uuid not null references auth.users(id) on delete cascade,
  season            text not null default '2026',
  rotation_number   int not null check (rotation_number between 1 and 6),
  wins              int not null default 0,
  losses            int not null default 0,
  primary key (owner_user_id, season, rotation_number)
);

-- ═══════════════════════════════════════════════════════════════
-- Row-Level Security — every user only sees their own data
-- ═══════════════════════════════════════════════════════════════
alter table public.profiles       enable row level security;
alter table public.matches        enable row level security;
alter table public.rallies        enable row level security;
alter table public.rotation_stats enable row level security;

-- profiles: user can read + update only their own profile
drop policy if exists "profiles_self_read"   on public.profiles;
drop policy if exists "profiles_self_update" on public.profiles;
create policy "profiles_self_read"   on public.profiles for select using (auth.uid() = user_id);
create policy "profiles_self_update" on public.profiles for update using (auth.uid() = user_id);

-- matches: user can CRUD only their own matches
drop policy if exists "matches_self_all" on public.matches;
create policy "matches_self_all" on public.matches
  for all
  using (auth.uid() = owner_user_id)
  with check (auth.uid() = owner_user_id);

-- rallies: user can CRUD only rallies tied to their matches
drop policy if exists "rallies_self_all" on public.rallies;
create policy "rallies_self_all" on public.rallies
  for all
  using (auth.uid() = owner_user_id)
  with check (auth.uid() = owner_user_id);

-- rotation_stats: user can CRUD only their own stats
drop policy if exists "rotation_stats_self_all" on public.rotation_stats;
create policy "rotation_stats_self_all" on public.rotation_stats
  for all
  using (auth.uid() = owner_user_id)
  with check (auth.uid() = owner_user_id);

-- ═══════════════════════════════════════════════════════════════
-- updated_at auto-touch for matches
-- ═══════════════════════════════════════════════════════════════
create or replace function public.touch_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists matches_touch_updated_at on public.matches;
create trigger matches_touch_updated_at
  before update on public.matches
  for each row execute function public.touch_updated_at();

-- ═══════════════════════════════════════════════════════════════
-- Realtime: enable so multiple devices on the same match stay synced
-- ═══════════════════════════════════════════════════════════════
alter publication supabase_realtime add table public.matches;
alter publication supabase_realtime add table public.rallies;

-- Done. Test by running:  select * from public.matches;
