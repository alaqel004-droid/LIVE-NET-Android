-- LIVE NET: clean initial schema for the new application.
-- Apply only to a NEW, empty Supabase project. Do not run on the legacy database.
-- Supabase Auth supplies auth.users; never store passwords in application tables.

begin;

create extension if not exists pgcrypto;

create table public.networks (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  currency_code text not null default 'YER',
  timezone text not null default 'Asia/Aden',
  created_at timestamptz not null default now(),
  is_active boolean not null default true
);

create table public.user_profiles (
  user_id uuid primary key references auth.users(id) on delete restrict,
  full_name text not null default '',
  phone text,
  role text not null default 'pending'
    check (role in ('pending','admin','operator','store_user','viewer')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.network_members (
  network_id uuid not null references public.networks(id) on delete restrict,
  user_id uuid not null references public.user_profiles(user_id) on delete restrict,
  member_role text not null check (member_role in ('admin','operator','viewer')),
  created_at timestamptz not null default now(),
  primary key (network_id,user_id)
);

create table public.stores (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  name text not null,
  contact_name text not null default '',
  phone text not null default '',
  is_active boolean not null default true,
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null
);

create table public.store_members (
  store_id uuid not null references public.stores(id) on delete restrict,
  user_id uuid not null references public.user_profiles(user_id) on delete restrict,
  member_role text not null default 'owner' check (member_role in ('owner','staff')),
  created_at timestamptz not null default now(),
  primary key (store_id,user_id)
);

create table public.store_applications (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  applicant_user_id uuid not null references auth.users(id) on delete restrict,
  store_name text not null,
  contact_name text not null default '',
  phone text not null default '',
  status text not null default 'PENDING' check (status in ('PENDING','APPROVED','REJECTED')),
  review_note text,
  reviewed_by uuid references auth.users(id) on delete restrict,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (network_id,applicant_user_id,id)
);

create table public.orders (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  store_id uuid not null references public.stores(id) on delete restrict,
  created_by uuid not null references auth.users(id) on delete restrict,
  item_description text not null,
  quantity integer not null check (quantity > 0),
  total_minor bigint not null default 0 check (total_minor >= 0),
  status text not null default 'PENDING' check (status in ('PENDING','APPROVED','REJECTED','CANCELLED')),
  rejection_reason text,
  reviewed_by uuid references auth.users(id) on delete restrict,
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.card_products (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  name text not null,
  denomination_minor bigint not null check (denomination_minor > 0),
  currency_code text not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.card_batches (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  product_id uuid not null references public.card_products(id) on delete restrict,
  batch_label text not null,
  quantity_received integer not null check (quantity_received > 0),
  quantity_remaining integer not null check (quantity_remaining >= 0 and quantity_remaining <= quantity_received),
  unit_cost_minor bigint not null default 0 check (unit_cost_minor >= 0),
  received_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete restrict
);

create table public.card_sales (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  store_id uuid not null references public.stores(id) on delete restrict,
  product_id uuid not null references public.card_products(id) on delete restrict,
  quantity integer not null check (quantity > 0),
  unit_price_minor bigint not null check (unit_price_minor >= 0),
  total_minor bigint generated always as (quantity::bigint * unit_price_minor) stored,
  sold_at timestamptz not null default now(),
  created_by uuid not null references auth.users(id) on delete restrict
);

create table public.financial_accounts (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  account_key text not null,
  account_name text not null,
  account_type text not null check (account_type in ('cashbox','bank','network_fund','personal')),
  owner_user_id uuid references auth.users(id) on delete restrict,
  currency_code text not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (network_id,account_key)
);

create table public.financial_entries (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  account_id uuid not null references public.financial_accounts(id) on delete restrict,
  entry_type text not null check (entry_type in
    ('INCOME','EXPENSE','TRANSFER_IN','TRANSFER_OUT','PERSONAL_CONTRIBUTION','PERSONAL_WITHDRAWAL','REVERSAL')),
  amount_minor bigint not null check (amount_minor > 0),
  currency_code text not null,
  description text not null default '',
  related_entry_id uuid references public.financial_entries(id) on delete restrict,
  reference_type text,
  reference_id uuid,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

create table public.network_settings (
  network_id uuid primary key references public.networks(id) on delete restrict,
  maintenance_fund_percent numeric(5,2) not null default 0
    check (maintenance_fund_percent >= 0 and maintenance_fund_percent <= 100),
  updated_by uuid references auth.users(id) on delete restrict,
  updated_at timestamptz not null default now()
);

create table public.devices (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  device_label text not null default '',
  platform text not null default 'android',
  last_seen_at timestamptz,
  revoked_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.sync_events (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  entity_type text not null,
  entity_id uuid not null,
  operation text not null check (operation in ('INSERT','UPDATE','ARCHIVE','REVIEW')),
  payload jsonb not null,
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  client_event_id uuid not null,
  created_at timestamptz not null default now(),
  unique (network_id,client_event_id)
);

create table public.audit_log (
  id bigint generated always as identity primary key,
  network_id uuid references public.networks(id) on delete restrict,
  actor_user_id uuid references auth.users(id) on delete restrict,
  action text not null,
  entity_type text not null,
  entity_id uuid,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index orders_network_status_created_idx on public.orders(network_id,status,created_at desc);
create index stores_network_active_idx on public.stores(network_id,is_active,archived_at);
create index financial_entries_account_created_idx on public.financial_entries(account_id,created_at desc);
create index card_sales_network_sold_idx on public.card_sales(network_id,sold_at desc);
create index sync_events_network_created_idx on public.sync_events(network_id,created_at);

-- New Auth users are pending until an administrator explicitly assigns access.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.user_profiles(user_id,full_name,phone,role)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name',''),
    nullif(new.phone,''),
    'pending'
  )
  on conflict (user_id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_livenet on auth.users;
create trigger on_auth_user_created_livenet
after insert on auth.users
for each row execute function public.handle_new_user();

create or replace function public.is_network_member(p_network_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.network_members nm
    join public.user_profiles up on up.user_id = nm.user_id
    where nm.network_id = p_network_id
      and nm.user_id = (select auth.uid())
      and up.is_active
  );
$$;

create or replace function public.is_network_admin(p_network_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.network_members nm
    join public.user_profiles up on up.user_id = nm.user_id
    where nm.network_id = p_network_id
      and nm.user_id = (select auth.uid())
      and nm.member_role = 'admin' and up.is_active
  );
$$;

create or replace function public.is_store_member(p_store_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.store_members sm
    join public.user_profiles up on up.user_id = sm.user_id
    where sm.store_id = p_store_id
      and sm.user_id = (select auth.uid()) and up.is_active
  );
$$;

-- Approval/rejection happens only on the server and only for a network admin.
create or replace function public.review_store_order(
  p_order_id uuid, p_approve boolean, p_rejection_reason text default null
)
returns public.orders
language plpgsql security definer set search_path = ''
as $$
declare v_order public.orders;
begin
  select * into v_order from public.orders where id = p_order_id for update;
  if not found then raise exception 'ORDER_NOT_FOUND'; end if;
  if not public.is_network_admin(v_order.network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if v_order.status <> 'PENDING' then raise exception 'ORDER_ALREADY_REVIEWED'; end if;
  if not p_approve and coalesce(length(trim(p_rejection_reason)),0) = 0 then
    raise exception 'REJECTION_REASON_REQUIRED';
  end if;

  update public.orders
  set status = case when p_approve then 'APPROVED' else 'REJECTED' end,
      rejection_reason = case when p_approve then null else trim(p_rejection_reason) end,
      reviewed_by = (select auth.uid()), reviewed_at = now()
  where id = p_order_id returning * into v_order;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_order.network_id,(select auth.uid()),
          case when p_approve then 'ORDER_APPROVED' else 'ORDER_REJECTED' end,
          'order',v_order.id,jsonb_build_object('reason',v_order.rejection_reason));
  return v_order;
end;
$$;

-- Financial history is append-only; corrections must be represented by reversal entries.
create or replace function public.prevent_financial_entry_mutation()
returns trigger language plpgsql set search_path = ''
as $$
begin
  raise exception 'FINANCIAL_ENTRIES_ARE_IMMUTABLE';
end;
$$;

create trigger financial_entries_no_update
before update or delete on public.financial_entries
for each row execute function public.prevent_financial_entry_mutation();

-- RLS on every application table.
alter table public.networks enable row level security;
alter table public.user_profiles enable row level security;
alter table public.network_members enable row level security;
alter table public.stores enable row level security;
alter table public.store_members enable row level security;
alter table public.store_applications enable row level security;
alter table public.orders enable row level security;
alter table public.card_products enable row level security;
alter table public.card_batches enable row level security;
alter table public.card_sales enable row level security;
alter table public.financial_accounts enable row level security;
alter table public.financial_entries enable row level security;
alter table public.network_settings enable row level security;
alter table public.devices enable row level security;
alter table public.sync_events enable row level security;
alter table public.audit_log enable row level security;

create policy profiles_read_self_or_admin on public.user_profiles for select to authenticated
using (user_id = (select auth.uid()) or exists (
  select 1 from public.network_members nm
  where nm.user_id = (select auth.uid()) and nm.member_role = 'admin'
));
create policy networks_read_member on public.networks for select to authenticated
using (public.is_network_member(id));
create policy network_members_read_member on public.network_members for select to authenticated
using (public.is_network_member(network_id));
create policy stores_read_authorized on public.stores for select to authenticated
using (public.is_network_admin(network_id) or public.is_store_member(id));
create policy store_members_read_authorized on public.store_members for select to authenticated
using (user_id = (select auth.uid()) or public.is_network_admin(
  (select s.network_id from public.stores s where s.id = store_id)
));
create policy applications_read_owner_or_admin on public.store_applications for select to authenticated
using (applicant_user_id = (select auth.uid()) or public.is_network_admin(network_id));
create policy applications_create_self on public.store_applications for insert to authenticated
with check (applicant_user_id = (select auth.uid()) and status = 'PENDING' and reviewed_by is null and reviewed_at is null);
create policy orders_read_authorized on public.orders for select to authenticated
using (public.is_network_admin(network_id) or public.is_store_member(store_id));
create policy card_products_read_member on public.card_products for select to authenticated
using (public.is_network_member(network_id));
create policy card_batches_admin_read on public.card_batches for select to authenticated
using (public.is_network_admin(network_id));
create policy card_sales_read_authorized on public.card_sales for select to authenticated
using (public.is_network_admin(network_id) or public.is_store_member(store_id));
create policy financial_accounts_admin_read on public.financial_accounts for select to authenticated
using (public.is_network_admin(network_id));
create policy financial_entries_admin_read on public.financial_entries for select to authenticated
using (public.is_network_admin(network_id));
create policy network_settings_admin_read on public.network_settings for select to authenticated
using (public.is_network_admin(network_id));
create policy devices_owner_or_admin_read on public.devices for select to authenticated
using (user_id = (select auth.uid()) or public.is_network_admin(network_id));
create policy sync_events_member_read on public.sync_events for select to authenticated
using (public.is_network_member(network_id));
create policy audit_log_admin_read on public.audit_log for select to authenticated
using (network_id is not null and public.is_network_admin(network_id));

-- Client-side direct writes to protected business tables are intentionally not granted.
-- Use authenticated, validated RPCs for order submission, card delivery, payments,
-- financial posting, store approval, and synchronization in subsequent migrations.
revoke all on all tables in schema public from anon, authenticated;
grant select on public.user_profiles, public.networks, public.network_members,
  public.stores, public.store_members, public.store_applications, public.orders,
  public.card_products, public.card_batches, public.card_sales,
  public.financial_accounts, public.financial_entries, public.network_settings,
  public.devices, public.sync_events, public.audit_log to authenticated;
grant insert on public.store_applications to authenticated;
grant execute on function public.is_network_member(uuid) to authenticated;
grant execute on function public.is_network_admin(uuid) to authenticated;
grant execute on function public.is_store_member(uuid) to authenticated;
grant execute on function public.review_store_order(uuid,boolean,text) to authenticated;

commit;

-- FIRST-ADMIN BOOTSTRAP (run manually once, replacing both placeholders):
-- 1) Create the first administrator's account using Supabase Auth.
-- 2) Create a network row and copy its UUID.
-- 3) Insert the administrator's user UUID and network UUID:
-- insert into public.network_members(network_id,user_id,member_role)
-- values ('<NETWORK_UUID>','<AUTH_USER_UUID>','admin');
-- update public.user_profiles set role='admin' where user_id='<AUTH_USER_UUID>';
-- Never expose the service_role key in the Android app.
