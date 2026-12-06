-- Valkrow Market database setup
-- Run this entire file in Supabase Dashboard > SQL Editor > New query.
-- Supabase Auth handles passwords. Never store passwords in application tables.

create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  account_type text not null default 'customer' check (account_type in ('customer','business')),
  created_at timestamptz not null default now()
);

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, full_name, account_type)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name', ''),
    case when new.raw_user_meta_data ->> 'account_type' = 'business' then 'business' else 'customer' end
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute procedure public.handle_new_user();

create table if not exists public.listings (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  name text not null check (char_length(name) between 2 and 100),
  category text not null check (category in ('Food','Fashion','Beauty','Electronics','Services')),
  town text not null check (char_length(town) between 2 and 100),
  description text not null check (char_length(description) between 5 and 1200),
  whatsapp text,
  image_url text,
  status text not null default 'active' check (status in ('active','paused')),
  created_at timestamptz not null default now()
);

create table if not exists public.saved_listings (
  user_id uuid not null references public.profiles(id) on delete cascade,
  listing_id uuid not null references public.listings(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, listing_id)
);

create index if not exists listings_status_created_at_idx on public.listings (status, created_at desc);
create index if not exists listings_owner_created_at_idx on public.listings (owner_id, created_at desc);

-- Explicit API privileges; Row Level Security below still controls each row.
grant usage on schema public to anon, authenticated;
grant select on public.listings to anon;
grant select, insert, update, delete on public.listings to authenticated;
grant select, insert on public.profiles to authenticated;
grant update (full_name) on public.profiles to authenticated;
grant select, insert, delete on public.saved_listings to authenticated;

alter table public.profiles enable row level security;
alter table public.listings enable row level security;
alter table public.saved_listings enable row level security;

drop policy if exists "Users can read their own profile" on public.profiles;
create policy "Users can read their own profile" on public.profiles
for select to authenticated using (id = (select auth.uid()));

-- Account type is chosen at signup and cannot be self-escalated later.
revoke update on public.profiles from authenticated;
grant update (full_name) on public.profiles to authenticated;

drop policy if exists "Users can update their own profile name" on public.profiles;
create policy "Users can update their own profile name" on public.profiles
for update to authenticated using (id = (select auth.uid()))
with check (id = (select auth.uid()));

drop policy if exists "Anyone can read active listings" on public.listings;
create policy "Anyone can read active listings" on public.listings
for select to anon, authenticated
using (status = 'active' or owner_id = (select auth.uid()));

drop policy if exists "Business owners can create their own listings" on public.listings;
create policy "Business owners can create their own listings" on public.listings
for insert to authenticated
with check (
  owner_id = (select auth.uid())
  and exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.account_type = 'business'
  )
);

drop policy if exists "Business owners can update their own listings" on public.listings;
create policy "Business owners can update their own listings" on public.listings
for update to authenticated
using (owner_id = (select auth.uid()))
with check (owner_id = (select auth.uid()));

drop policy if exists "Business owners can delete their own listings" on public.listings;
create policy "Business owners can delete their own listings" on public.listings
for delete to authenticated
using (owner_id = (select auth.uid()));

drop policy if exists "Users can read their own saved listings" on public.saved_listings;
create policy "Users can read their own saved listings" on public.saved_listings
for select to authenticated using (user_id = (select auth.uid()));

drop policy if exists "Users can save listings for themselves" on public.saved_listings;
create policy "Users can save listings for themselves" on public.saved_listings
for insert to authenticated with check (user_id = (select auth.uid()));

drop policy if exists "Users can remove their own saved listings" on public.saved_listings;
create policy "Users can remove their own saved listings" on public.saved_listings
for delete to authenticated using (user_id = (select auth.uid()));

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('listing-images', 'listing-images', true, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = true, file_size_limit = 5242880, allowed_mime_types = array['image/jpeg','image/png','image/webp'];

drop policy if exists "Public can view listing images" on storage.objects;
create policy "Public can view listing images" on storage.objects
for select to anon, authenticated using (bucket_id = 'listing-images');

drop policy if exists "Business owners upload images into their folder" on storage.objects;
create policy "Business owners upload images into their folder" on storage.objects
for insert to authenticated with check (
  bucket_id = 'listing-images'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.account_type = 'business')
);

drop policy if exists "Business owners update their own images" on storage.objects;
create policy "Business owners update their own images" on storage.objects
for update to authenticated using (
  bucket_id = 'listing-images'
  and (storage.foldername(name))[1] = (select auth.uid())::text
) with check (
  bucket_id = 'listing-images'
  and (storage.foldername(name))[1] = (select auth.uid())::text
);

drop policy if exists "Business owners delete their own images" on storage.objects;
create policy "Business owners delete their own images" on storage.objects
for delete to authenticated using (
  bucket_id = 'listing-images'
  and (storage.foldername(name))[1] = (select auth.uid())::text
);
