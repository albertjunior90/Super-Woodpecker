-- Super Woodpecker: standalone Supabase Postgres schema + Row-Level Security (RLS)
-- Apply this file directly in your Supabase Dashboard -> SQL Editor
-- or with the Supabase CLI (`supabase db push`). No Antigravity dependency required.

create table if not exists public.user_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  analysis_config jsonb not null default '{"maiaElo": 2200, "coveragePercent": 70.0, "stockfishDepth": 14}'::jsonb,
  lichess_username text,
  chesscom_username text,
  updated_at timestamptz not null default now()
);

create table if not exists public.collections (
  user_id uuid not null references auth.users(id) on delete cascade,
  id text not null,
  name text not null,
  games jsonb not null default '[]'::jsonb,
  current_game_index integer not null default 0,
  current_mistake_index integer not null default 0,
  completed_cycles integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  primary key (user_id, id)
);

create index if not exists idx_collections_user_updated
  on public.collections (user_id, updated_at desc);

create table if not exists public.collected_analyses (
  user_id uuid not null references auth.users(id) on delete cascade,
  cache_key text not null,
  game_id text not null,
  result jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (user_id, cache_key)
);

create index if not exists idx_collected_analyses_user_game
  on public.collected_analyses (user_id, game_id);

-- Explicit Data API privileges: authenticated users only, no anon table access.
grant usage on schema public to anon, authenticated;
revoke all on public.user_profiles from public, anon;
revoke all on public.collections from public, anon;
revoke all on public.collected_analyses from public, anon;
grant select, insert, update, delete on public.user_profiles to authenticated;
grant select, insert, update, delete on public.collections to authenticated;
grant select, insert, update, delete on public.collected_analyses to authenticated;

-- Enable Row-Level Security on all exposed tables.
alter table public.user_profiles enable row level security;
alter table public.collections enable row level security;
alter table public.collected_analyses enable row level security;

-- Policies for user_profiles (TO authenticated + cached (select auth.uid()))
drop policy if exists "Users can view own profile" on public.user_profiles;
create policy "Users can view own profile"
  on public.user_profiles for select
  to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists "Users can insert own profile" on public.user_profiles;
create policy "Users can insert own profile"
  on public.user_profiles for insert
  to authenticated
  with check ((select auth.uid()) = user_id);

drop policy if exists "Users can update own profile" on public.user_profiles;
create policy "Users can update own profile"
  on public.user_profiles for update
  to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

drop policy if exists "Users can delete own profile" on public.user_profiles;
create policy "Users can delete own profile"
  on public.user_profiles for delete
  to authenticated
  using ((select auth.uid()) = user_id);

-- Policies for collections
drop policy if exists "Users can view own collections" on public.collections;
create policy "Users can view own collections"
  on public.collections for select
  to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists "Users can insert own collections" on public.collections;
create policy "Users can insert own collections"
  on public.collections for insert
  to authenticated
  with check ((select auth.uid()) = user_id);

drop policy if exists "Users can update own collections" on public.collections;
create policy "Users can update own collections"
  on public.collections for update
  to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

drop policy if exists "Users can delete own collections" on public.collections;
create policy "Users can delete own collections"
  on public.collections for delete
  to authenticated
  using ((select auth.uid()) = user_id);

-- Policies for collected_analyses
drop policy if exists "Users can view own analyses" on public.collected_analyses;
create policy "Users can view own analyses"
  on public.collected_analyses for select
  to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists "Users can insert own analyses" on public.collected_analyses;
create policy "Users can insert own analyses"
  on public.collected_analyses for insert
  to authenticated
  with check ((select auth.uid()) = user_id);

drop policy if exists "Users can update own analyses" on public.collected_analyses;
create policy "Users can update own analyses"
  on public.collected_analyses for update
  to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

drop policy if exists "Users can delete own analyses" on public.collected_analyses;
create policy "Users can delete own analyses"
  on public.collected_analyses for delete
  to authenticated
  using ((select auth.uid()) = user_id);
