-- LIVE NET fresh database foundation
-- Independent from the legacy ALL_MIGRATIONS.sql. Do not run legacy migrations.
begin;
create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text,
  phone text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create or replace function public.live_net_touch_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin new.updated_at = now(); return new; end; $$;

create or replace function public.live_net_handle_new_auth_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, display_name)
  values (new.id, nullif(trim(new.raw_user_meta_data ->> 'display_name'), ''))
  on conflict (id) do nothing;
  return new;
end; $$;

drop trigger if exists live_net_auth_user_created on auth.users;
create trigger live_net_auth_user_created after insert on auth.users
for each row execute function public.live_net_handle_new_auth_user();

-- Backfill profiles for Auth users that existed before this fresh schema was installed.
insert into public.profiles (id, display_name)
select u.id, nullif(trim(u.raw_user_meta_data ->> 'display_name'), '')
from auth.users u
on conflict (id) do nothing;

create table if not exists public.networks (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) between 2 and 120),
  currency_code char(3) not null default 'SAR',
  status text not null default 'active' check (status in ('active','suspended','archived')),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.network_memberships (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null check (role in ('owner','admin','operator','viewer')),
  status text not null default 'active' check (status in ('invited','active','suspended','left')),
  created_at timestamptz not null default now(),
  unique (network_id, user_id)
);

create or replace function public.live_net_is_member(p_network_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.network_memberships m
    where m.network_id = p_network_id and m.user_id = auth.uid() and m.status = 'active');
$$;

create or replace function public.live_net_is_admin(p_network_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.network_memberships m
    where m.network_id = p_network_id and m.user_id = auth.uid()
      and m.status = 'active' and m.role in ('owner','admin'));
$$;

create or replace function public.live_net_can_access_operations(p_network_id uuid)
returns boolean language sql stable security definer set search_path = '' as $ln_can_access$
  select exists (select 1 from public.network_memberships m
    where m.network_id=p_network_id and m.user_id=auth.uid()
      and m.status='active' and m.role in ('owner','admin','operator'));
$ln_can_access$;

create or replace function public.live_net_create_network(p_name text, p_currency_code text default 'SAR')
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_network_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_currency_code !~ '^[A-Z]{3}$' then raise exception 'Invalid currency code'; end if;
  insert into public.networks(name, currency_code, created_by)
  values (trim(p_name), p_currency_code) returning id into v_network_id;
  insert into public.network_memberships(network_id, user_id, role, status)
  values (v_network_id, auth.uid(), 'owner', 'active');
  return v_network_id;
end; $$;

create table if not exists public.network_settings (
  network_id uuid primary key references public.networks(id) on delete cascade,
  maintenance_allocation_percent numeric(5,2) check (maintenance_allocation_percent between 0 and 100),
  personal_account_split_a numeric(5,2) check (personal_account_split_a between 0 and 100),
  personal_account_split_b numeric(5,2) check (personal_account_split_b between 0 and 100),
  settings jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

create table if not exists public.stores (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 120),
  status text not null default 'active' check (status in ('active','inactive','archived')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (network_id, name)
);

create table if not exists public.store_memberships (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null default 'operator' check (role in ('manager','operator','viewer')),
  status text not null default 'active' check (status in ('active','suspended')),
  created_at timestamptz not null default now(),
  unique (store_id, user_id)
);

create table if not exists public.financial_accounts (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  account_type text not null check (account_type in ('network','maintenance','personal','operational')),
  name text not null check (length(trim(name)) between 1 and 120),
  owner_user_id uuid references public.profiles(id),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  check ((account_type = 'personal' and owner_user_id is not null) or (account_type <> 'personal' and owner_user_id is null))
);

create table if not exists public.audit_events (
  id bigint generated always as identity primary key,
  network_id uuid references public.networks(id) on delete cascade,
  actor_user_id uuid references public.profiles(id) on delete set null,
  event_type text not null,
  entity_type text,
  entity_id text,
  event_data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

alter table public.profiles enable row level security;
alter table public.networks enable row level security;
alter table public.network_memberships enable row level security;
alter table public.network_settings enable row level security;
alter table public.stores enable row level security;
alter table public.store_memberships enable row level security;
alter table public.financial_accounts enable row level security;
alter table public.audit_events enable row level security;

drop trigger if exists profiles_touch_updated_at on public.profiles;
create trigger profiles_touch_updated_at before update on public.profiles
for each row execute function public.live_net_touch_updated_at();
drop trigger if exists networks_touch_updated_at on public.networks;
create trigger networks_touch_updated_at before update on public.networks
for each row execute function public.live_net_touch_updated_at();
drop trigger if exists stores_touch_updated_at on public.stores;
create trigger stores_touch_updated_at before update on public.stores
for each row execute function public.live_net_touch_updated_at();
drop trigger if exists network_settings_touch_updated_at on public.network_settings;
create trigger network_settings_touch_updated_at before update on public.network_settings
for each row execute function public.live_net_touch_updated_at();

create policy profiles_read_self on public.profiles for select to authenticated using (id = auth.uid());
create policy profiles_update_self on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());
create policy networks_read_member on public.networks for select to authenticated using (public.live_net_is_member(id));
create policy memberships_read_member on public.network_memberships for select to authenticated using (public.live_net_is_member(network_id));
create policy settings_read_member on public.network_settings for select to authenticated using (public.live_net_is_member(network_id));
create policy settings_admin_update on public.network_settings for update to authenticated using (public.live_net_is_admin(network_id)) with check (public.live_net_is_admin(network_id));
create policy stores_read_member on public.stores for select to authenticated using (public.live_net_is_member(network_id));
create policy store_memberships_read_network on public.store_memberships for select to authenticated using (exists (select 1 from public.stores s where s.id = store_id and public.live_net_is_member(s.network_id)));
create policy financial_accounts_read_member on public.financial_accounts for select to authenticated using (public.live_net_can_access_operations(network_id));
create policy audit_read_admin on public.audit_events for select to authenticated using (network_id is not null and public.live_net_is_admin(network_id));

revoke all on function public.live_net_handle_new_auth_user() from public, anon, authenticated;
revoke all on function public.live_net_is_member(uuid) from public, anon;
revoke all on function public.live_net_is_admin(uuid) from public, anon;
revoke all on function public.live_net_can_access_operations(uuid) from public, anon;
revoke all on function public.live_net_create_network(text,text) from public, anon;
grant execute on function public.live_net_is_member(uuid) to authenticated;
grant execute on function public.live_net_is_admin(uuid) to authenticated;
grant execute on function public.live_net_can_access_operations(uuid) to authenticated;
grant execute on function public.live_net_create_network(text,text) to authenticated;
grant select, update on public.profiles to authenticated;
grant select on public.networks, public.network_memberships, public.network_settings, public.stores, public.store_memberships, public.financial_accounts, public.audit_events to authenticated;
grant update on public.network_settings to authenticated;

-- Complete network bootstrap: settings and the two system accounts are created atomically.
create or replace function public.live_net_create_network(p_name text, p_currency_code text default 'SAR')
returns uuid language plpgsql security definer set search_path = '' as $ln_bootstrap$
declare v_network_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_name is null or length(trim(p_name)) not between 2 and 120 then raise exception 'Invalid network name'; end if;
  if p_currency_code is null or char_length(p_currency_code) <> 3 or p_currency_code !~ '^[A-Z]{3}' then raise exception 'Invalid currency code'; end if;
  insert into public.networks(name, currency_code, created_by) values (trim(p_name), p_currency_code, auth.uid()) returning id into v_network_id;
  insert into public.network_memberships(network_id, user_id, role, status) values (v_network_id, auth.uid(), 'owner', 'active');
  insert into public.network_settings(network_id) values (v_network_id);
  insert into public.financial_accounts(network_id, account_type, name)
    values (v_network_id, 'network', 'الحساب العام'), (v_network_id, 'maintenance', 'حساب صيانة وتطوير الشبكة');
  return v_network_id;
end; $ln_bootstrap$;

commit;