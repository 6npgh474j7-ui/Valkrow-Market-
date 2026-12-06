-- Valkrow Market subscription and payment foundation
-- Run in Supabase SQL Editor after schema.sql and complaints_antifraud.sql.
-- This migration does NOT initiate or collect payments. Gateway credentials and
-- verified server-side payment callbacks are required before paid plans activate.

create table if not exists public.subscription_plans (
  code text primary key,
  name text not null,
  monthly_price_ghs numeric(10,2) not null check (monthly_price_ghs >= 0),
  product_limit integer check (product_limit is null or product_limit >= 0),
  description text not null,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

insert into public.subscription_plans (code, name, monthly_price_ghs, product_limit, description)
values
  ('starter', 'Market Starter', 0, 5, 'For individuals and businesses getting started'),
  ('growth', 'Market Growth', 25, 30, 'For growing businesses that need more room to sell'),
  ('elite', 'Market Elite', 50, null, 'For established businesses seeking premium marketplace tools')
on conflict (code) do update set
  name = excluded.name,
  monthly_price_ghs = excluded.monthly_price_ghs,
  product_limit = excluded.product_limit,
  description = excluded.description;

create table if not exists public.seller_subscriptions (
  seller_id uuid primary key references public.profiles(id) on delete cascade,
  plan_code text not null default 'starter' references public.subscription_plans(code),
  status text not null default 'active'
    check (status in ('active','grace_period','expired','cancelled')),
  started_at timestamptz,
  expires_at timestamptz,
  grace_ends_at timestamptz,
  updated_at timestamptz not null default now(),
  constraint seller_subscription_dates_check check (
    (plan_code = 'starter' and started_at is null and expires_at is null and grace_ends_at is null)
    or
    (plan_code <> 'starter' and started_at is not null and expires_at is not null
      and grace_ends_at = expires_at + interval '1 hour')
  )
);

create index if not exists seller_subscriptions_expiry_idx
  on public.seller_subscriptions (grace_ends_at)
  where plan_code <> 'starter' and status in ('active','grace_period');

create table if not exists public.subscription_payments (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references public.profiles(id) on delete cascade,
  plan_code text not null references public.subscription_plans(code),
  amount_ghs numeric(10,2) not null check (amount_ghs > 0),
  currency text not null default 'GHS' check (currency = 'GHS'),
  billing_period text not null default 'monthly' check (billing_period = 'monthly'),
  provider text not null default 'pending_setup',
  provider_reference text unique,
  status text not null default 'pending'
    check (status in ('pending','successful','failed','abandoned','refunded')),
  initiated_at timestamptz not null default now(),
  confirmed_at timestamptz,
  raw_provider_status text,
  created_at timestamptz not null default now()
);

create index if not exists subscription_payments_seller_created_idx
  on public.subscription_payments (seller_id, created_at desc);

alter table public.subscription_plans enable row level security;
alter table public.seller_subscriptions enable row level security;
alter table public.subscription_payments enable row level security;

grant select on public.subscription_plans to anon, authenticated;
grant select on public.seller_subscriptions to authenticated;
grant select on public.subscription_payments to authenticated;
revoke insert, update, delete on public.seller_subscriptions from anon, authenticated;
revoke insert, update, delete on public.subscription_payments from anon, authenticated;

drop policy if exists "Anyone can view active subscription plans" on public.subscription_plans;
create policy "Anyone can view active subscription plans" on public.subscription_plans
for select to anon, authenticated using (active = true);

drop policy if exists "Sellers can view their own subscription" on public.seller_subscriptions;
create policy "Sellers can view their own subscription" on public.seller_subscriptions
for select to authenticated using (seller_id = (select auth.uid()));

drop policy if exists "Sellers can view their own subscription payments" on public.subscription_payments;
create policy "Sellers can view their own subscription payments" on public.subscription_payments
for select to authenticated using (seller_id = (select auth.uid()));

-- Ensure every existing business account has a free starter subscription.
insert into public.seller_subscriptions (seller_id, plan_code, status)
select p.id, 'starter', 'active'
from public.profiles p
where p.account_type = 'business'
on conflict (seller_id) do nothing;

-- Create a starter subscription automatically for newly created business profiles.
create or replace function public.create_starter_subscription()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.account_type = 'business' then
    insert into public.seller_subscriptions (seller_id, plan_code, status)
    values (new.id, 'starter', 'active')
    on conflict (seller_id) do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists create_starter_subscription_after_profile on public.profiles;
create trigger create_starter_subscription_after_profile
after insert on public.profiles
for each row execute function public.create_starter_subscription();

-- Server-side expiry job/function will apply the one-hour grace deadline.
-- Paid plans must only be activated by a verified payment-provider callback.
-- Never expose service-role credentials in the browser.
