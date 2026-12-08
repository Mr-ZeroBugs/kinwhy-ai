-- KinWhy AI Production Database Schema (Supabase Postgres + RLS + Realtime)
-- Run this once in Supabase SQL Editor.

create extension if not exists "pgcrypto";

-- 1. User profiles & plate preference
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text,
  plate_profile text not null default 'standard'
    check (plate_profile in ('standard', 'active', 'endurance')),
  role text not null default 'patient'
    check (role in ('patient', 'caregiver', 'clinician')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name', split_part(new.email, '@', 1))
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

-- 2. Meal records (stores ratio, score, and private storage paths for user photos)
create table if not exists public.meals (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  meal_type text not null default 'main_meal'
    check (meal_type in ('main_meal', 'snack', 'drink')),
  meal_weight double precision not null default 1.0,
  is_food boolean not null default true,
  ratio jsonb not null default '{"veg":0,"carb":0,"protein":0}'::jsonb,
  score integer,
  class_areas jsonb not null default '{}'::jsonb,
  advice jsonb not null default '[]'::jsonb,
  photo_path text,
  overlay_path text,
  source text not null default 'web'
    check (source in ('web', 'wearable')),
  model_version text
);

alter table public.meals add column if not exists photo_path text;
alter table public.meals add column if not exists overlay_path text;

create index if not exists meals_user_created_idx on public.meals (user_id, created_at desc);

-- 3. Caregiver & clinician sharing links
create table if not exists public.caregiver_links (
  id uuid primary key default gen_random_uuid(),
  patient_id uuid not null references auth.users(id) on delete cascade,
  caregiver_id uuid references auth.users(id) on delete set null,
  invite_code text unique not null,
  status text not null default 'pending'
    check (status in ('pending', 'active', 'revoked')),
  created_at timestamptz not null default now()
);

-- Enable Row Level Security
alter table public.profiles enable row level security;
alter table public.meals enable row level security;
alter table public.caregiver_links enable row level security;

-- Profiles policies
create policy "profiles_select_own_or_linked" on public.profiles
  for select using (
    auth.uid() = id
    or exists (
      select 1 from public.caregiver_links cl
      where cl.status = 'active'
        and (
          (cl.patient_id = profiles.id and cl.caregiver_id = auth.uid())
          or (cl.caregiver_id = profiles.id and cl.patient_id = auth.uid())
        )
    )
  );

create policy "profiles_insert_own" on public.profiles
  for insert with check (auth.uid() = id);

create policy "profiles_update_own" on public.profiles
  for update using (auth.uid() = id) with check (auth.uid() = id);

-- Meals policies
create policy "meals_select_own_or_caregiver" on public.meals
  for select using (
    auth.uid() = user_id
    or exists (
      select 1 from public.caregiver_links cl
      where cl.patient_id = meals.user_id
        and cl.caregiver_id = auth.uid()
        and cl.status = 'active'
    )
  );

create policy "meals_insert_own" on public.meals
  for insert with check (auth.uid() = user_id);

create policy "meals_update_own" on public.meals
  for update using (auth.uid() = user_id) with check (auth.uid() = user_id);

create policy "meals_delete_own" on public.meals
  for delete using (auth.uid() = user_id);

-- Caregiver link policies
create policy "links_select_participant" on public.caregiver_links
  for select using (auth.uid() = patient_id or auth.uid() = caregiver_id);

create policy "links_patient_manage" on public.caregiver_links
  for all using (auth.uid() = patient_id) with check (auth.uid() = patient_id);

-- RPC allowing a signed-in caregiver to accept an invite code safely
create or replace function public.accept_caregiver_invite(p_code text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_updated integer;
begin
  update public.caregiver_links
  set caregiver_id = auth.uid(), status = 'active'
  where invite_code = upper(trim(p_code))
    and status = 'pending'
    and patient_id <> auth.uid();
  get diagnostics v_updated = row_count;
  return v_updated > 0;
end;
$$;

-- Enable Realtime updates for caregiver dashboards
alter publication supabase_realtime add table public.meals;

-- 4. Private Encrypted Storage Bucket for Meal Photos (owner + linked caregivers via RLS)
insert into storage.buckets (id, name, public)
values ('meal-photos', 'meal-photos', false)
on conflict (id) do nothing;

drop policy if exists "meal_photos_select_own_or_caregiver" on storage.objects;
create policy "meal_photos_select_own_or_caregiver" on storage.objects
  for select using (
    bucket_id = 'meal-photos'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or exists (
        select 1 from public.caregiver_links cl
        where cl.patient_id::text = (storage.foldername(name))[1]
          and cl.caregiver_id = auth.uid()
          and cl.status = 'active'
      )
    )
  );

drop policy if exists "meal_photos_insert_own" on storage.objects;
create policy "meal_photos_insert_own" on storage.objects
  for insert with check (
    bucket_id = 'meal-photos'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "meal_photos_update_own" on storage.objects;
create policy "meal_photos_update_own" on storage.objects
  for update using (
    bucket_id = 'meal-photos'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "meal_photos_delete_own" on storage.objects;
create policy "meal_photos_delete_own" on storage.objects
  for delete using (
    bucket_id = 'meal-photos'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- 7. In-app account deletion (App Store Guideline 5.1.1(v))
-- Called by the iOS app (POST /rest/v1/rpc/delete_my_account). Deletes the caller's photos and then
-- their auth user; every table above references auth.users ON DELETE CASCADE, so profile, meals and
-- caregiver links are removed with it.
create or replace function public.delete_my_account()
returns void
language plpgsql
security definer
set search_path = public, auth, storage
as $$
declare
  uid uuid := auth.uid();
begin
  if uid is null then
    raise exception 'not authenticated';
  end if;
  delete from storage.objects
    where bucket_id = 'meal-photos'
      and (storage.foldername(name))[1] = uid::text;
  delete from auth.users where id = uid;
end;
$$;

revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;
