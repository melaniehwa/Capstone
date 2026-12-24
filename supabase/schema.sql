-- create extension if not exists vector with schema extensions;

-- create table if not exists public.posts (
--   id uuid primary key default gen_random_uuid(),
--   author_id uuid not null references auth.users(id) on delete cascade,
--   title text not null check (char_length(title) between 1 and 160),
--   body text not null check (char_length(body) between 1 and 20000),
--   image_path text,
--   created_at timestamptz not null default now(),
--   updated_at timestamptz not null default now()
-- );

-- create table if not exists public.post_chunks (
--   id bigserial primary key,
--   post_id uuid not null references public.posts(id) on delete cascade,
--   chunk_index integer not null,
--   content text not null,
--   embedding extensions.vector(768) not null,
--   unique (post_id, chunk_index)
-- );

-- create index if not exists posts_created_at_idx on public.posts (created_at desc);
-- create index if not exists post_chunks_post_id_idx on public.post_chunks (post_id);

-- alter table public.posts enable row level security;
-- alter table public.post_chunks enable row level security;

-- create policy "Anyone can read posts" on public.posts
--   for select to anon, authenticated using (true);
-- create policy "Authors can create posts" on public.posts
--   for insert to authenticated with check ((select auth.uid()) = author_id);
-- create policy "Authors can edit posts" on public.posts
--   for update to authenticated using ((select auth.uid()) = author_id)
--   with check ((select auth.uid()) = author_id);
-- create policy "Authors can delete posts" on public.posts
--   for delete to authenticated using ((select auth.uid()) = author_id);

-- -- Embeddings are accessed only by the trusted FastAPI database connection.
-- revoke all on public.post_chunks from anon, authenticated;

-- insert into storage.buckets (id, name, public)
-- values ('post-images', 'post-images', true)
-- on conflict (id) do update set public = true;

-- -- Image writes happen through the FastAPI server with the service role key.
-- create policy "Public post images" on storage.objects
--   for select to anon, authenticated using (bucket_id = 'post-images');

-- Pawprints database setup.
-- Run in Supabase: Dashboard > SQL Editor > New query > paste > Run.
-- Safe to run again after updates: every statement is repeatable.

-- ============ 1. Milestones (used by pawprints-supabase.html) ============
create table if not exists public.milestones (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users(id) on delete cascade,
  author_name text,
  pet         text not null,
  type        text not null,
  title       text not null,
  date        date not null,
  weight      numeric,
  notes       text,
  photo_path  text,
  shared      boolean not null default false,
  created_at  timestamptz not null default now()
);
create index if not exists milestones_user_idx   on public.milestones (user_id);
create index if not exists milestones_shared_idx on public.milestones (shared) where shared;

alter table public.milestones enable row level security;

-- Read: your own posts, plus anyone's posts marked shared
drop policy if exists "read own or shared" on public.milestones;
create policy "read own or shared" on public.milestones
  for select to authenticated using (auth.uid() = user_id or shared);

-- Write: only your own rows
drop policy if exists "insert own" on public.milestones;
create policy "insert own" on public.milestones
  for insert to authenticated with check (auth.uid() = user_id);
drop policy if exists "update own" on public.milestones;
create policy "update own" on public.milestones
  for update to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "delete own" on public.milestones;
create policy "delete own" on public.milestones
  for delete to authenticated using (auth.uid() = user_id);

-- ============ 2. AI helper usage (used by main.py AND the dog-helper edge function) ============
-- One row per question. Both backends count a user's rows from the last hour against AI_REQUESTS_PER_HOUR.
create table if not exists public.ai_usage (
  id         bigint generated always as identity primary key,
  user_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
create index if not exists ai_usage_user_time_idx on public.ai_usage (user_id, created_at desc);

alter table public.ai_usage enable row level security;

drop policy if exists "read own usage" on public.ai_usage;
create policy "read own usage" on public.ai_usage
  for select to authenticated using (auth.uid() = user_id);
drop policy if exists "log own usage" on public.ai_usage;
create policy "log own usage" on public.ai_usage
  for insert to authenticated with check (auth.uid() = user_id);
-- No update or delete policy on purpose: users cannot erase their own usage to dodge the limit.

-- ============ 3. Photos (bucket name must match BUCKET in pawprints-supabase.html) ============
-- Public-read bucket; each user can only write inside their own folder (<user_id>/...).
insert into storage.buckets (id, name, public) values ('pet-photos', 'pet-photos', true)
  on conflict (id) do nothing;

drop policy if exists "upload to own folder" on storage.objects;
create policy "upload to own folder" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'pet-photos' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "delete own photos" on storage.objects;
create policy "delete own photos" on storage.objects
  for delete to authenticated
  using (bucket_id = 'pet-photos' and (storage.foldername(name))[1] = auth.uid()::text);
  