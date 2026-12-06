-- Valkrow Market product catalogue migration
-- Run once in Supabase Dashboard > SQL Editor > New query.
create table if not exists public.products (
 id uuid primary key default gen_random_uuid(),
 listing_id uuid not null references public.listings(id) on delete cascade,
 name text not null check (char_length(name) between 2 and 100),
 description text not null check (char_length(description) between 2 and 800),
 price numeric(12,2) check (price is null or price >= 0),
 image_url text,
 status text not null default 'available' check (status in ('available','out_of_stock')),
 created_at timestamptz not null default now()
);
create index if not exists products_listing_created_at_idx on public.products (listing_id,created_at desc);
create index if not exists products_status_created_at_idx on public.products (status,created_at desc);
grant select on public.products to anon,authenticated;
grant insert,update,delete on public.products to authenticated;
alter table public.products enable row level security;
drop policy if exists "Anyone can view available products for active listings" on public.products;
create policy "Anyone can view available products for active listings" on public.products
for select to anon,authenticated using (
 (status='available' and exists(select 1 from public.listings l where l.id=listing_id and l.status='active'))
 or exists(select 1 from public.listings l where l.id=listing_id and l.owner_id=(select auth.uid()))
);
drop policy if exists "Business owners can add products to their own listings" on public.products;
create policy "Business owners can add products to their own listings" on public.products
for insert to authenticated with check (exists(select 1 from public.listings l where l.id=listing_id and l.owner_id=(select auth.uid())));
drop policy if exists "Business owners can update products on their own listings" on public.products;
create policy "Business owners can update products on their own listings" on public.products
for update to authenticated using (exists(select 1 from public.listings l where l.id=listing_id and l.owner_id=(select auth.uid()))) with check (exists(select 1 from public.listings l where l.id=listing_id and l.owner_id=(select auth.uid())));
drop policy if exists "Business owners can delete products on their own listings" on public.products;
create policy "Business owners can delete products on their own listings" on public.products
for delete to authenticated using (exists(select 1 from public.listings l where l.id=listing_id and l.owner_id=(select auth.uid())));
