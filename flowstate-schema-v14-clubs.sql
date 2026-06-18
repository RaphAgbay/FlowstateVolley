-- ═══════════════════════════════════════════════════════════════
-- FlowState v14 — Multi-tenant clubs
--
-- Introduces clubs as the top-level tenant for FlowState. Every
-- coach belongs to one or more clubs via club_memberships; matches,
-- players, and rotation_stats get a nullable club_id so the existing
-- RLS policies (owner_user_id-based) keep working while the new
-- club-based policies layer on top.
--
-- Decisions baked in (from product call):
--   • Only coaches log in. Roles are head_coach / assistant_coach /
--     director — no player or parent role.
--   • Admin-controlled provisioning. No self-service "create club"
--     for visitors. The admin allowlist lives in the HTML
--     (ADMIN_EMAILS) and is enforced by UI gating + RLS via
--     membership (admin = head_coach of every club they care about).
--   • No cross-club visibility. RLS scopes hard at the club boundary.
--   • No payment integration. clubs.status flips manually as
--     contracts are signed/lapsed.
--
-- Seeds Valor Volleyball Club + FOGG Volleyball Club as the first
-- two production clubs and assigns raphagbay@gmail.com as head_coach
-- in both (plus a "Maria's Test" club holding existing test data).
--
-- All RLS additions are ADDITIVE. Legacy owner_user_id policies stay
-- in place so no current user is locked out. A future v15 will harden
-- by removing the legacy policies and making club_id NOT NULL.
--
-- Safe to re-run. Idempotent on all DDL and seed steps.
--
-- Paste in Supabase → SQL Editor → New query → Run AS A SINGLE BLOCK.
-- ═══════════════════════════════════════════════════════════════

begin;

-- ─── 1. clubs ──────────────────────────────────────────────────────
-- The tenant. Settings JSON reserved for per-club future config
-- (default best-of, momentum weight overrides, theme color, etc.).
create table if not exists public.clubs (
  id          uuid primary key default extensions.uuid_generate_v4(),
  name        text not null check (char_length(name) between 1 and 80),
  slug        text not null unique check (slug ~ '^[a-z0-9-]+$'),
  status      text not null default 'active'
              check (status in ('active', 'suspended', 'archived')),
  settings    jsonb not null default '{}'::jsonb,
  created_at  timestamptz not null default now()
);

create index if not exists clubs_status_idx on public.clubs(status);


-- ─── 2. club_memberships ───────────────────────────────────────────
-- One row per (user, club, role). A user can hold multiple roles
-- across clubs (e.g. head_coach at Valor + director at FOGG).
create table if not exists public.club_memberships (
  club_id    uuid not null references public.clubs(id) on delete cascade,
  user_id    uuid not null references auth.users(id) on delete cascade,
  role       text not null check (role in ('head_coach', 'assistant_coach', 'director')),
  joined_at  timestamptz not null default now(),
  primary key (club_id, user_id)
);

create index if not exists club_memberships_user_idx on public.club_memberships(user_id);
create index if not exists club_memberships_club_idx on public.club_memberships(club_id);


-- ─── 3. pending_club_invites ───────────────────────────────────────
-- Email-based invites resolved into club_memberships on first sign-in.
-- Mirrors the existing pending_invites pattern for match collaborators.
-- Note: case-insensitive uniqueness lives in a separate UNIQUE INDEX
-- below — Postgres doesn't allow function expressions inside an inline
-- UNIQUE constraint, so this is the canonical workaround.
create table if not exists public.pending_club_invites (
  id          uuid primary key default extensions.uuid_generate_v4(),
  club_id     uuid not null references public.clubs(id) on delete cascade,
  email       text not null,
  role        text not null check (role in ('head_coach', 'assistant_coach', 'director')),
  invited_by  uuid references auth.users(id) on delete set null,
  created_at  timestamptz not null default now()
);

-- Case-insensitive uniqueness on (club_id, email). Doubles as the
-- lookup index for resolve_my_pending_invites() — kills two birds.
create unique index if not exists pending_club_invites_unique_idx
  on public.pending_club_invites (club_id, lower(email));

create index if not exists pending_club_invites_email_idx
  on public.pending_club_invites(lower(email));


-- ─── 4. club_id columns on top-level resources ─────────────────────
-- Nullable for now — legacy rows backfilled below; future v15 will
-- drop nullability after a stability window.
alter table public.matches
  add column if not exists club_id uuid references public.clubs(id) on delete set null;
alter table public.players
  add column if not exists club_id uuid references public.clubs(id) on delete set null;
alter table public.rotation_stats
  add column if not exists club_id uuid references public.clubs(id) on delete set null;

create index if not exists matches_club_idx on public.matches(club_id) where club_id is not null;
create index if not exists players_club_idx on public.players(club_id) where club_id is not null;
create index if not exists rotation_stats_club_idx on public.rotation_stats(club_id) where club_id is not null;


-- ─── 5. Helper function — used in every RLS policy below ───────────
-- SECURITY DEFINER + pinned search_path so the membership lookup runs
-- regardless of the caller's RLS state. stable so Postgres can cache
-- within a single query.
create or replace function public.user_is_club_member(p_club_id uuid, p_role text default null)
returns boolean
language sql stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.club_memberships
    where club_id = p_club_id
      and user_id = auth.uid()
      and (p_role is null or role = p_role)
  );
$$;
grant execute on function public.user_is_club_member(uuid, text) to authenticated;


-- ─── 6. RLS — additive (legacy owner_user_id policies stay) ────────

-- clubs: members can see their clubs.
alter table public.clubs enable row level security;
drop policy if exists "clubs_member_select" on public.clubs;
create policy "clubs_member_select" on public.clubs
  for select using (public.user_is_club_member(id));

-- club_memberships: see your own memberships, or any membership in
-- a club where you're head_coach (so head coaches can manage rosters).
alter table public.club_memberships enable row level security;
drop policy if exists "club_memberships_self_select" on public.club_memberships;
create policy "club_memberships_self_select" on public.club_memberships
  for select using (
    user_id = auth.uid()
    or public.user_is_club_member(club_id, 'head_coach')
  );

-- pending_club_invites: an invitee can see invites addressed to their
-- email, and a head coach can see invites for their club.
alter table public.pending_club_invites enable row level security;
drop policy if exists "pending_invites_email_select" on public.pending_club_invites;
create policy "pending_invites_email_select" on public.pending_club_invites
  for select using (
    lower(email) = lower(coalesce((select email from auth.users where id = auth.uid()), ''))
    or public.user_is_club_member(club_id, 'head_coach')
  );
-- Head coaches can add / remove invites for their club.
drop policy if exists "pending_invites_head_coach_write" on public.pending_club_invites;
create policy "pending_invites_head_coach_write" on public.pending_club_invites
  for all using (public.user_is_club_member(club_id, 'head_coach'))
  with check (public.user_is_club_member(club_id, 'head_coach'));

-- matches: layered on top of existing owner-based policies.
drop policy if exists "matches_club_select" on public.matches;
create policy "matches_club_select" on public.matches
  for select using (club_id is not null and public.user_is_club_member(club_id));
drop policy if exists "matches_club_insert" on public.matches;
create policy "matches_club_insert" on public.matches
  for insert with check (club_id is null or public.user_is_club_member(club_id));
drop policy if exists "matches_club_update" on public.matches;
create policy "matches_club_update" on public.matches
  for update using (
    club_id is not null and (
      public.user_is_club_member(club_id, 'head_coach')
      or public.user_is_club_member(club_id, 'assistant_coach')
    )
  );
drop policy if exists "matches_club_delete" on public.matches;
create policy "matches_club_delete" on public.matches
  for delete using (club_id is not null and public.user_is_club_member(club_id, 'head_coach'));

-- players: same role gating as matches.
drop policy if exists "players_club_select" on public.players;
create policy "players_club_select" on public.players
  for select using (club_id is not null and public.user_is_club_member(club_id));
drop policy if exists "players_club_insert" on public.players;
create policy "players_club_insert" on public.players
  for insert with check (club_id is null or public.user_is_club_member(club_id));
drop policy if exists "players_club_update" on public.players;
create policy "players_club_update" on public.players
  for update using (
    club_id is not null and (
      public.user_is_club_member(club_id, 'head_coach')
      or public.user_is_club_member(club_id, 'assistant_coach')
    )
  );
drop policy if exists "players_club_delete" on public.players;
create policy "players_club_delete" on public.players
  for delete using (club_id is not null and public.user_is_club_member(club_id, 'head_coach'));

-- rotation_stats: season-level data, head_coach + assistant_coach can write.
drop policy if exists "rotation_stats_club_all" on public.rotation_stats;
create policy "rotation_stats_club_all" on public.rotation_stats
  for all using (club_id is null or public.user_is_club_member(club_id))
  with check (club_id is null or public.user_is_club_member(club_id));


-- ─── 7. RPC: resolve pending invites on sign-in ────────────────────
-- Called by the client right after auth completes. Returns the count
-- of invites resolved (mostly for the "Joined N clubs" toast).
create or replace function public.resolve_my_pending_invites()
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email   text;
  v_user_id uuid := auth.uid();
  v_count   int  := 0;
begin
  if v_user_id is null then return 0; end if;
  select email into v_email from auth.users where id = v_user_id;
  if v_email is null then return 0; end if;

  -- Resolve: insert memberships for any invites matching this user's
  -- email. on conflict skips duplicates (already a member).
  with resolved as (
    insert into public.club_memberships (club_id, user_id, role)
    select club_id, v_user_id, role
    from public.pending_club_invites
    where lower(email) = lower(v_email)
    on conflict do nothing
    returning club_id
  )
  select count(*) into v_count from resolved;

  -- Clean up the now-resolved invite rows.
  delete from public.pending_club_invites
   where lower(email) = lower(v_email);

  return v_count;
end;
$$;
grant execute on function public.resolve_my_pending_invites() to authenticated;


-- ─── 8. Admin RPC: create a club + auto-add admin as head_coach ────
-- Wrapped as an RPC so the admin doesn't need direct INSERT privs on
-- club_memberships for clubs they don't yet belong to (chicken-and-egg
-- problem with the RLS policies above). Hardcoded admin allowlist
-- — keep in sync with ADMIN_EMAILS in the HTML.
create or replace function public.admin_create_club(p_name text, p_slug text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_email   text;
  v_club_id uuid;
begin
  if v_user_id is null then
    raise exception 'not authenticated';
  end if;
  select email into v_email from auth.users where id = v_user_id;
  if lower(v_email) not in ('raphagbay@gmail.com') then
    raise exception 'forbidden: caller is not an admin';
  end if;

  insert into public.clubs (name, slug, status)
  values (p_name, p_slug, 'active')
  returning id into v_club_id;

  insert into public.club_memberships (club_id, user_id, role)
  values (v_club_id, v_user_id, 'head_coach')
  on conflict do nothing;

  return v_club_id;
end;
$$;
grant execute on function public.admin_create_club(text, text) to authenticated;


-- ─── 9. Seed Valor + FOGG + raphagbay@gmail.com memberships ────────
do $$
declare
  v_admin_id uuid;
  v_valor_id uuid;
  v_fogg_id  uuid;
  v_maria_id uuid;
begin
  -- Admin user id (might not exist yet if they haven't signed in).
  select id into v_admin_id from auth.users where lower(email) = 'raphagbay@gmail.com' limit 1;

  -- Insert clubs (or find existing).
  insert into public.clubs (name, slug, status)
    values ('Valor Volleyball Club', 'valor-volleyball-club', 'active')
    on conflict (slug) do nothing;
  insert into public.clubs (name, slug, status)
    values ('FOGG Volleyball Club', 'fogg-volleyball-club', 'active')
    on conflict (slug) do nothing;
  insert into public.clubs (name, slug, status)
    values ('Maria''s Test', 'marias-test', 'active')
    on conflict (slug) do nothing;

  select id into v_valor_id from public.clubs where slug = 'valor-volleyball-club' limit 1;
  select id into v_fogg_id  from public.clubs where slug = 'fogg-volleyball-club'  limit 1;
  select id into v_maria_id from public.clubs where slug = 'marias-test'           limit 1;

  -- Admin memberships: head_coach in all three clubs.
  if v_admin_id is not null then
    insert into public.club_memberships (club_id, user_id, role) values
      (v_valor_id, v_admin_id, 'head_coach'),
      (v_fogg_id,  v_admin_id, 'head_coach'),
      (v_maria_id, v_admin_id, 'head_coach')
    on conflict do nothing;
  else
    raise notice 'raphagbay@gmail.com not in auth.users yet — sign in once, then re-run this block to seed memberships.';
  end if;

  -- Backfill existing data: every match/player/rotation_stats owned by
  -- the admin gets routed to "Maria's Test" so it's preserved but
  -- isolated from real customer data.
  if v_admin_id is not null and v_maria_id is not null then
    update public.matches        set club_id = v_maria_id where owner_user_id = v_admin_id and club_id is null;
    update public.players        set club_id = v_maria_id where owner_user_id = v_admin_id and club_id is null;
    update public.rotation_stats set club_id = v_maria_id where owner_user_id = v_admin_id and club_id is null;
  end if;
end $$;


commit;

-- ── Verify ────────────────────────────────────────────────────────
-- 1) Three clubs seeded:
--   select name, slug, status from public.clubs order by created_at;
-- 2) Admin has memberships in all three:
--   select c.name, cm.role from public.club_memberships cm
--   join public.clubs c on c.id = cm.club_id
--   where cm.user_id = (select id from auth.users where lower(email) = 'raphagbay@gmail.com');
-- 3) Existing matches backfilled (count should be > 0):
--   select count(*) from public.matches where club_id is not null;
-- 4) Helper function works:
--   select public.user_is_club_member((select id from public.clubs where slug = 'valor-volleyball-club'));
