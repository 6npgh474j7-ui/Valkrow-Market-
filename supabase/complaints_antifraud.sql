-- Valkrow Market: private complaints and anti-fraud foundation
-- Run in Supabase SQL Editor after the existing marketplace schema.

alter table public.profiles
  add column if not exists is_admin boolean not null default false,
  add column if not exists account_status text not null default 'active'
    check (account_status in ('active','temporarily_restricted','suspended'));

create table if not exists public.complaints (
  id uuid primary key default gen_random_uuid(),
  reference_code text not null unique,
  complainant_id uuid references public.profiles(id) on delete set null,
  is_anonymous boolean not null default false,
  complainant_contact text,
  report_type text not null check (report_type in ('seller','buyer','platform','fraud','safety')),
  reason text not null check (char_length(reason) between 2 and 80),
  subject text not null check (char_length(subject) between 4 and 140),
  details text not null check (char_length(details) between 20 and 4000),
  reported_user_id uuid references public.profiles(id) on delete set null,
  reported_listing_id uuid references public.listings(id) on delete set null,
  status text not null default 'pending'
    check (status in ('pending','reviewing','resolved','rejected')),
  admin_notes text,
  resolution text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint complaints_not_self_report check (
    reported_user_id is null or complainant_id is null or reported_user_id <> complainant_id
  )
);

create index if not exists complaints_created_at_idx on public.complaints(created_at desc);
create index if not exists complaints_status_idx on public.complaints(status, created_at desc);
create index if not exists complaints_reported_user_idx on public.complaints(reported_user_id);

alter table public.complaints enable row level security;

grant select on public.complaints to authenticated;
grant update (status, admin_notes, resolution, updated_at) on public.complaints to authenticated;
revoke insert, delete on public.complaints from anon, authenticated;

drop policy if exists "Only admins can read complaints" on public.complaints;
create policy "Only admins can read complaints" on public.complaints
for select to authenticated
using (
  exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.is_admin = true
  )
);

drop policy if exists "Only admins can update complaints" on public.complaints;
create policy "Only admins can update complaints" on public.complaints
for update to authenticated
using (
  exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.is_admin = true
  )
)
with check (
  exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.is_admin = true
  )
);

-- Submission happens through this function so anonymous reports do not retain the
-- reporter's account ID. Anonymous here means anonymous to Valkrow staff as well.
create or replace function public.submit_marketplace_complaint(
  p_report_type text,
  p_reason text,
  p_subject text,
  p_details text,
  p_is_anonymous boolean default false,
  p_contact text default null,
  p_reported_user_id uuid default null,
  p_reported_listing_id uuid default null
)
returns table (complaint_id uuid, complaint_reference text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_ref text;
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception 'Please sign in before submitting a report.';
  end if;
  if p_report_type not in ('seller','buyer','platform','fraud','safety') then
    raise exception 'Choose a valid report type.';
  end if;
  if char_length(trim(coalesce(p_reason,''))) not between 2 and 80 then
    raise exception 'Enter a valid complaint reason.';
  end if;
  if char_length(trim(coalesce(p_subject,''))) not between 4 and 140 then
    raise exception 'Subject must be between 4 and 140 characters.';
  end if;
  if char_length(trim(coalesce(p_details,''))) not between 20 and 4000 then
    raise exception 'Please provide at least 20 characters of detail.';
  end if;
  if p_reported_user_id is not null and p_reported_user_id = v_user then
    raise exception 'You cannot report your own account.';
  end if;
  v_ref := 'VKM-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,10));
  insert into public.complaints (
    reference_code, complainant_id, is_anonymous, complainant_contact,
    report_type, reason, subject, details, reported_user_id, reported_listing_id
  ) values (
    v_ref,
    case when coalesce(p_is_anonymous,false) then null else v_user end,
    coalesce(p_is_anonymous,false),
    case when coalesce(p_is_anonymous,false) then null else nullif(trim(p_contact),'') end,
    p_report_type, trim(p_reason), trim(p_subject), trim(p_details),
    p_reported_user_id, p_reported_listing_id
  ) returning id into v_id;
  return query select v_id, v_ref;
end;
$$;

revoke all on function public.submit_marketplace_complaint(text,text,text,text,boolean,text,uuid,uuid) from public;
grant execute on function public.submit_marketplace_complaint(text,text,text,text,boolean,text,uuid,uuid) to authenticated;

-- Account restrictions are an admin-controlled field; users cannot change it.
revoke update on public.profiles from authenticated;
grant update (full_name) on public.profiles to authenticated;
