-- Valkrow Market monetisation foundation
-- Safe, additive setup. Do not run until the pricing and payment provider are finalised.
-- Existing profiles and listings are preserved. No payment is collected by this migration.

create table if not exists public.subscription_plans (
  code text primary key,
  name text not null,
  monthly_price_ghs numeric(10,2),
  annual_price_ghs numeric(10,2),
  product_limit integer,
  description text not null default '',
  features jsonb not null default '[]'::jsonb,
  active boolean not null default false,
  created_at timestamptz not null default now(),
  constraint subscription_plans_monthly_price_check
    check (monthly_price_ghs is null or monthly_price_ghs >= 0),
  constraint subscription_plans_annual_price_check
    check (annual_price_ghs is null or annual_price_ghs >= 0),
  constraint subscription_plans_product_limit_check
    check (product_limit is null or product_limit >= 0)
);

-- Permit unresolved prices to remain NULL until the owner approves them.
alter table public.subscription_plans
  alter column monthly_price_ghs drop not null;

alter table public.subscription_plans
  add column if not exists annual_price_ghs numeric(10,2),
  add column if not exists features jsonb not null default '[]'::jsonb;

insert into public.subscription_plans
  (code, name, monthly_price_ghs, annual_price_ghs, product_limit, description, active)
values
  ('free', 'Free', 0, null, 5, 'Free marketplace access for sellers', true),
  ('mart_pro', 'Mart Pro', null, null, null, 'Optional paid seller plan; price and benefits awaiting approval', false),
  ('super_mart', 'Super Mart', null, null, null, 'Optional advanced seller plan; price and benefits awaiting approval', false),
  ('premium', 'Premium', 50, null, null, 'Premium seller plan; annual price and benefits awaiting approval', false)
on conflict (code) do update set
  name = excluded.name,
  monthly_price_ghs = excluded.monthly_price_ghs,
  annual_price_ghs = excluded.annual_price_ghs,
  description = excluded.description,
  active = excluded.active;

create table if not exists public.seller_subscriptions (
  seller_id uuid primary key references public.profiles(id) on delete cascade,
  plan_code text not null default 'free' references public.subscription_plans(code),
  status text not null default 'active'
    check (status in ('active','grace_period','expired','cancelled')),
  started_at timestamptz,
  expires_at timestamptz,
  grace_ends_at timestamptz,
  updated_at timestamptz not null default now(),
  constraint seller_subscription_dates_check check (
    (plan_code = 'free' and started_at is null and expires_at is null and grace_ends_at is null)
    or
    (plan_code <> 'free' and started_at is not null and expires_at is not null
      and grace_ends_at = expires_at + interval '1 hour')
  )
);

create index if not exists seller_subscriptions_expiry_idx
  on public.seller_subscriptions (grace_ends_at)
  where plan_code <> 'free' and status in ('active','grace_period');

create table if not exists public.subscription_payments (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references public.profiles(id) on delete cascade,
  plan_code text not null references public.subscription_plans(code),
  amount_ghs numeric(10,2) not null check (amount_ghs > 0),
  currency text not null default 'GHS' check (currency = 'GHS'),
  billing_period text not null check (billing_period in ('monthly','annual')),
  provider text not null,
  provider_reference text unique,
  status text not null default 'pending'
    check (status in ('pending','successful','failed','abandoned','refunded')),
  initiated_at timestamptz not null default now(),
  confirmed_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists subscription_payments_seller_created_idx
  on public.subscription_payments (seller_id, created_at desc);

-- Promotions are one-off purchases tied to a seller's own listing.
-- No Boost/TOP prices or durations are enabled until explicitly approved.
create table if not exists public.promotion_packages (
  code text primary key,
  name text not null check (name in ('Boost','TOP')),
  duration_days integer not null check (duration_days > 0),
  price_ghs numeric(10,2) check (price_ghs is null or price_ghs > 0),
  description text not null default '',
  active boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.listing_promotions (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  seller_id uuid not null references public.profiles(id) on delete cascade,
  package_code text not null references public.promotion_packages(code),
  amount_ghs numeric(10,2) not null check (amount_ghs > 0),
  provider text not null,
  provider_reference text unique,
  payment_status text not null default 'pending'
    check (payment_status in ('pending','successful','failed','abandoned','refunded')),
  starts_at timestamptz,
  ends_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists listing_promotions_active_idx
  on public.listing_promotions (listing_id, ends_at)
  where payment_status = 'successful';

alter table public.subscription_plans enable row level security;
alter table public.seller_subscriptions enable row level security;
alter table public.subscription_payments enable row level security;
alter table public.promotion_packages enable row level security;
alter table public.listing_promotions enable row level security;

grant select on public.subscription_plans to anon, authenticated;
grant select on public.promotion_packages to anon, authenticated;
grant select on public.seller_subscriptions to authenticated;
grant select on public.subscription_payments to authenticated;
grant select on public.listing_promotions to authenticated;

drop policy if exists "Anyone can view active subscription plans" on public.subscription_plans;
create policy "Anyone can view active subscription plans" on public.subscription_plans
for select to anon, authenticated using (active = true);

drop policy if exists "Anyone can view active promotion packages" on public.promotion_packages;
create policy "Anyone can view active promotion packages" on public.promotion_packages
for select to anon, authenticated using (active = true);

drop policy if exists "Sellers can view their own subscription" on public.seller_subscriptions;
create policy "Sellers can view their own subscription" on public.seller_subscriptions
for select to authenticated using (seller_id = (select auth.uid()));

drop policy if exists "Sellers can view their own subscription payments" on public.subscription_payments;
create policy "Sellers can view their own subscription payments" on public.subscription_payments
for select to authenticated using (seller_id = (select auth.uid()));

drop policy if exists "Sellers can view their own listing promotions" on public.listing_promotions;
create policy "Sellers can view their own listing promotions" on public.listing_promotions
for select to authenticated using (seller_id = (select auth.uid()));

-- Clients cannot grant themselves paid plans or mark payments successful.
revoke insert, update, delete on public.seller_subscriptions from anon, authenticated;
revoke insert, update, delete on public.subscription_payments from anon, authenticated;
revoke insert, update, delete on public.listing_promotions from anon, authenticated;
revoke insert, update, delete on public.subscription_plans from anon, authenticated;
revoke insert, update, delete on public.promotion_packages from anon, authenticated;

-- Give existing business profiles the free plan without overwriting existing subscriptions.
insert into public.seller_subscriptions (seller_id, plan_code, status)
select p.id, 'free', 'active'
from public.profiles p
where p.account_type = 'business'
on conflict (seller_id) do nothing;

create or replace function public.create_free_seller_subscription()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.account_type = 'business' then
    insert into public.seller_subscriptions (seller_id, plan_code, status)
    values (new.id, 'free', 'active')
    on conflict (seller_id) do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists create_free_seller_subscription_after_profile on public.profiles;
create trigger create_free_seller_subscription_after_profile
after insert on public.profiles
for each row execute function public.create_free_seller_subscription();

-- Trusted server-side worker can call this function to enforce the one-hour grace period.
-- A scheduler must be configured separately; creating this function alone does not schedule it.
create or replace function public.expire_overdue_seller_subscriptions()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  changed_count integer;
begin
  update public.seller_subscriptions
  set plan_code = 'free',
      status = 'expired',
      started_at = null,
      expires_at = null,
      grace_ends_at = null,
      updated_at = now()
  where plan_code <> 'free'
    and status in ('active','grace_period')
    and grace_ends_at <= now();

  get diagnostics changed_count = row_count;

  update public.seller_subscriptions
  set status = 'grace_period',
      updated_at = now()
  where plan_code <> 'free'
    and status = 'active'
    and expires_at <= now()
    and grace_ends_at > now();

  return changed_count;
end;
$$;

revoke all on function public.expire_overdue_seller_subscriptions() from public, anon, authenticated;
grant execute on function public.expire_overdue_seller_subscriptions() to service_role;

-- IMPORTANT:
-- 1. Payment provider checkout and verified webhooks are not implemented by this SQL.
-- 2. Only trusted server-side verification may mark a payment successful and activate a plan.
-- 3. Configure a trusted scheduler to call expire_overdue_seller_subscriptions().
-- 4. Do not expose the Supabase service-role key in the website.
