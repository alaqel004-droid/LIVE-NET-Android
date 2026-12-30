-- LIVE NET database setup
-- Ordered concatenation of migrations 001-008. Apply ONLY to the dedicated empty LIVE NET Supabase project.
-- Do not run on a legacy database or a project containing existing data.

-- ===== 001_initial_schema.sql =====
-- LIVE NET: clean initial schema for the new application.
-- Apply only to a NEW, empty Supabase project. Do not run on the legacy database.
-- Supabase Auth supplies auth.users; never store passwords in application tables.

begin;

create extension if not exists pgcrypto;

create table public.networks (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  currency_code text not null,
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

-- ===== 002_secure_workflows.sql =====
-- LIVE NET: controlled application workflows and RPC-only business writes.
-- Apply after 001_initial_schema.sql in the NEW Supabase project only.
begin;

-- A profile administrator can only see profiles sharing a network with them.
drop policy if exists profiles_read_self_or_admin on public.user_profiles;
create policy profiles_read_self_or_network_admin on public.user_profiles
for select to authenticated
using (
  user_id = (select auth.uid())
  or exists (
    select 1
    from public.network_members mine
    join public.network_members target on target.network_id = mine.network_id
    where mine.user_id = (select auth.uid())
      and mine.member_role = 'admin'
      and target.user_id = user_profiles.user_id
  )
);

-- Prevent multiple pending applications by the same account for the same network.
create unique index if not exists one_pending_store_application_per_user
on public.store_applications(network_id, applicant_user_id)
where status = 'PENDING';

create index if not exists store_applications_review_queue_idx
on public.store_applications(network_id, created_at desc)
where status = 'PENDING';

-- Submit a store application without trusting client-supplied applicant identity.
create or replace function public.submit_store_application(
  p_network_id uuid,
  p_store_name text,
  p_contact_name text default '',
  p_phone text default ''
)
returns public.store_applications
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := (select auth.uid());
  v_result public.store_applications;
begin
  if v_user_id is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not exists (select 1 from public.networks n where n.id = p_network_id and n.is_active) then
    raise exception 'NETWORK_NOT_AVAILABLE';
  end if;
  if length(trim(coalesce(p_store_name,''))) < 2 then raise exception 'STORE_NAME_REQUIRED'; end if;
  if exists (
    select 1 from public.store_applications a
    where a.network_id = p_network_id and a.applicant_user_id = v_user_id
      and a.status = 'PENDING'
  ) then raise exception 'APPLICATION_ALREADY_PENDING'; end if;

  insert into public.store_applications(
    network_id, applicant_user_id, store_name, contact_name, phone
  ) values (
    p_network_id, v_user_id, trim(p_store_name),
    trim(coalesce(p_contact_name,'')), trim(coalesce(p_phone,''))
  ) returning * into v_result;

  return v_result;
end;
$$;

-- Review a store application. Approval creates the store and its owner membership
-- atomically; rejection requires a reason. Only a network administrator may review.
create or replace function public.review_store_application(
  p_application_id uuid,
  p_approve boolean,
  p_review_note text default null
)
returns public.store_applications
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_app public.store_applications;
  v_store_id uuid;
begin
  select * into v_app
  from public.store_applications
  where id = p_application_id
  for update;

  if not found then raise exception 'APPLICATION_NOT_FOUND'; end if;
  if not public.is_network_admin(v_app.network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if v_app.status <> 'PENDING' then raise exception 'APPLICATION_ALREADY_REVIEWED'; end if;
  if not p_approve and length(trim(coalesce(p_review_note,''))) = 0 then
    raise exception 'REJECTION_REASON_REQUIRED';
  end if;

  if p_approve then
    insert into public.stores(
      network_id, name, contact_name, phone, created_by
    ) values (
      v_app.network_id, v_app.store_name, v_app.contact_name,
      v_app.phone, (select auth.uid())
    ) returning id into v_store_id;

    insert into public.store_members(store_id, user_id, member_role)
    values (v_store_id, v_app.applicant_user_id, 'owner');

    update public.user_profiles
    set role = 'store_user', updated_at = now()
    where user_id = v_app.applicant_user_id
      and role = 'pending';
  end if;

  update public.store_applications
  set status = case when p_approve then 'APPROVED' else 'REJECTED' end,
      review_note = case when p_approve then null else trim(p_review_note) end,
      reviewed_by = (select auth.uid()),
      reviewed_at = now()
  where id = p_application_id
  returning * into v_app;

  insert into public.audit_log(
    network_id, actor_user_id, action, entity_type, entity_id, details
  ) values (
    v_app.network_id, (select auth.uid()),
    case when p_approve then 'STORE_APPLICATION_APPROVED' else 'STORE_APPLICATION_REJECTED' end,
    'store_application', v_app.id,
    jsonb_build_object('store_id', v_store_id, 'note', v_app.review_note)
  );

  return v_app;
end;
$$;

-- Store users can submit orders only for stores to which they belong.
create or replace function public.submit_store_order(
  p_store_id uuid,
  p_item_description text,
  p_quantity integer,
  p_total_minor bigint default 0
)
returns public.orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network_id uuid;
  v_result public.orders;
  v_user_id uuid := (select auth.uid());
begin
  if v_user_id is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'INVALID_QUANTITY'; end if;
  if p_total_minor is null or p_total_minor < 0 then raise exception 'INVALID_TOTAL'; end if;
  if length(trim(coalesce(p_item_description,''))) < 1 then raise exception 'ITEM_DESCRIPTION_REQUIRED'; end if;

  select s.network_id into v_network_id
  from public.stores s
  where s.id = p_store_id and s.is_active and s.archived_at is null;

  if v_network_id is null then raise exception 'STORE_NOT_AVAILABLE'; end if;
  if not public.is_store_member(p_store_id) then raise exception 'NOT_AUTHORIZED'; end if;

  insert into public.orders(
    network_id, store_id, created_by, item_description, quantity, total_minor
  ) values (
    v_network_id, p_store_id, v_user_id, trim(p_item_description), p_quantity, p_total_minor
  ) returning * into v_result;

  insert into public.audit_log(
    network_id, actor_user_id, action, entity_type, entity_id, details
  ) values (
    v_network_id, v_user_id, 'ORDER_SUBMITTED', 'order', v_result.id,
    jsonb_build_object('quantity', p_quantity, 'total_minor', p_total_minor)
  );

  return v_result;
end;
$$;

-- Remove direct client write paths. All privileged operations go through validated RPCs.
revoke insert, update, delete on public.store_applications from authenticated;
revoke insert, update, delete on public.orders from authenticated;
revoke insert, update, delete on public.stores, public.store_members from authenticated;
revoke insert, update, delete on public.user_profiles from authenticated;

-- SECURITY DEFINER functions must not remain executable by PUBLIC/anon.
revoke execute on all functions in schema public from public, anon;
grant execute on function public.is_network_member(uuid) to authenticated;
grant execute on function public.is_network_admin(uuid) to authenticated;
grant execute on function public.is_store_member(uuid) to authenticated;
grant execute on function public.review_store_order(uuid,boolean,text) to authenticated;
grant execute on function public.submit_store_application(uuid,text,text,text) to authenticated;
grant execute on function public.review_store_application(uuid,boolean,text) to authenticated;
grant execute on function public.submit_store_order(uuid,text,integer,bigint) to authenticated;

commit;

-- ===== 003_card_inventory_and_payments.sql =====
-- LIVE NET: card stock ledger and store payment receipts.
-- Apply after 001 and 002 in the NEW Supabase project only.
begin;

create table public.store_card_inventory (
  network_id uuid not null references public.networks(id) on delete restrict,
  store_id uuid not null references public.stores(id) on delete restrict,
  product_id uuid not null references public.card_products(id) on delete restrict,
  quantity_available integer not null default 0 check (quantity_available >= 0),
  updated_at timestamptz not null default now(),
  primary key (store_id, product_id)
);

create table public.card_inventory_movements (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  store_id uuid not null references public.stores(id) on delete restrict,
  product_id uuid not null references public.card_products(id) on delete restrict,
  batch_id uuid references public.card_batches(id) on delete restrict,
  movement_type text not null check (movement_type in ('DELIVERY','SALE','RETURN','ADJUSTMENT')),
  quantity_delta integer not null check (quantity_delta <> 0),
  reference_id uuid,
  note text not null default '',
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

create index card_inventory_movements_store_idx
on public.card_inventory_movements(store_id, created_at desc);
create index store_card_inventory_network_idx
on public.store_card_inventory(network_id, store_id);

create table public.payment_receipts (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  store_id uuid not null references public.stores(id) on delete restrict,
  receipt_number text not null,
  amount_minor bigint not null check (amount_minor > 0),
  currency_code text not null,
  payment_method text not null check (payment_method in ('CASH','BANK_TRANSFER')),
  transfer_reference text,
  status text not null default 'PENDING' check (status in ('PENDING','CONFIRMED','REJECTED')),
  note text not null default '',
  submitted_by uuid not null references auth.users(id) on delete restrict,
  reviewed_by uuid references auth.users(id) on delete restrict,
  reviewed_at timestamptz,
  financial_entry_id uuid references public.financial_entries(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (network_id, receipt_number)
);

create index payment_receipts_network_status_idx
on public.payment_receipts(network_id, status, created_at desc);

alter table public.store_card_inventory enable row level security;
alter table public.card_inventory_movements enable row level security;
alter table public.payment_receipts enable row level security;

create policy store_inventory_read_authorized on public.store_card_inventory
for select to authenticated
using (public.is_network_admin(network_id) or public.is_store_member(store_id));

create policy inventory_movements_read_authorized on public.card_inventory_movements
for select to authenticated
using (public.is_network_admin(network_id) or public.is_store_member(store_id));

create policy payment_receipts_read_authorized on public.payment_receipts
for select to authenticated
using (public.is_network_admin(network_id) or public.is_store_member(store_id));

grant select on public.store_card_inventory, public.card_inventory_movements, public.payment_receipts to authenticated;

-- Deliver stock from a network batch to a store. Batch decrement and store credit
-- are committed atomically, with row locks preventing concurrent over-allocation.
create or replace function public.deliver_cards_to_store(
  p_batch_id uuid,
  p_store_id uuid,
  p_quantity integer,
  p_note text default ''
)
returns public.card_inventory_movements
language plpgsql security definer set search_path = ''
as $$
declare
  v_batch public.card_batches;
  v_network_id uuid;
  v_result public.card_inventory_movements;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'INVALID_QUANTITY'; end if;

  select * into v_batch from public.card_batches where id = p_batch_id for update;
  if not found then raise exception 'BATCH_NOT_FOUND'; end if;
  if not public.is_network_admin(v_batch.network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if v_batch.quantity_remaining < p_quantity then raise exception 'INSUFFICIENT_BATCH_STOCK'; end if;

  select s.network_id into v_network_id
  from public.stores s
  where s.id = p_store_id and s.network_id = v_batch.network_id
    and s.is_active and s.archived_at is null;
  if v_network_id is null then raise exception 'STORE_NOT_AVAILABLE'; end if;

  update public.card_batches
  set quantity_remaining = quantity_remaining - p_quantity
  where id = p_batch_id;

  insert into public.store_card_inventory(network_id,store_id,product_id,quantity_available,updated_at)
  values (v_network_id,p_store_id,v_batch.product_id,p_quantity,now())
  on conflict (store_id,product_id)
  do update set quantity_available = public.store_card_inventory.quantity_available + excluded.quantity_available,
                updated_at = now();

  insert into public.card_inventory_movements(
    network_id,store_id,product_id,batch_id,movement_type,quantity_delta,note,created_by
  ) values (
    v_network_id,p_store_id,v_batch.product_id,p_batch_id,'DELIVERY',p_quantity,
    coalesce(p_note,''),(select auth.uid())
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_network_id,(select auth.uid()),'CARDS_DELIVERED','card_inventory',v_result.id,
          jsonb_build_object('store_id',p_store_id,'product_id',v_batch.product_id,'quantity',p_quantity));
  return v_result;
end;
$$;

-- Record cards sold by a store. The inventory row is locked to prevent negative stock.
create or replace function public.record_store_card_sale(
  p_store_id uuid,
  p_product_id uuid,
  p_quantity integer,
  p_unit_price_minor bigint
)
returns public.card_sales
language plpgsql security definer set search_path = ''
as $$
declare
  v_network_id uuid;
  v_balance integer;
  v_result public.card_sales;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'INVALID_QUANTITY'; end if;
  if p_unit_price_minor is null or p_unit_price_minor < 0 then raise exception 'INVALID_PRICE'; end if;
  if not public.is_store_member(p_store_id) then raise exception 'NOT_AUTHORIZED'; end if;

  select s.network_id into v_network_id
  from public.stores s
  where s.id = p_store_id and s.is_active and s.archived_at is null;
  if v_network_id is null then raise exception 'STORE_NOT_AVAILABLE'; end if;

  if not exists (
    select 1 from public.card_products p
    where p.id = p_product_id and p.network_id = v_network_id and p.is_active
  ) then raise exception 'PRODUCT_NOT_AVAILABLE'; end if;

  select i.quantity_available into v_balance
  from public.store_card_inventory i
  where i.store_id = p_store_id and i.product_id = p_product_id
  for update;
  if not found or v_balance < p_quantity then raise exception 'INSUFFICIENT_STORE_STOCK'; end if;

  update public.store_card_inventory
  set quantity_available = quantity_available - p_quantity, updated_at = now()
  where store_id = p_store_id and product_id = p_product_id;

  insert into public.card_sales(
    network_id,store_id,product_id,quantity,unit_price_minor,created_by
  ) values (
    v_network_id,p_store_id,p_product_id,p_quantity,p_unit_price_minor,(select auth.uid())
  ) returning * into v_result;

  insert into public.card_inventory_movements(
    network_id,store_id,product_id,movement_type,quantity_delta,reference_id,note,created_by
  ) values (
    v_network_id,p_store_id,p_product_id,'SALE',-p_quantity,v_result.id,
    'Store card sale',(select auth.uid())
  );

  return v_result;
end;
$$;

-- Submit a payment receipt. Confirmation and accounting entry are separate
-- so a store cannot self-confirm a payment.
create or replace function public.submit_payment_receipt(
  p_store_id uuid,
  p_receipt_number text,
  p_amount_minor bigint,
  p_payment_method text,
  p_transfer_reference text default null,
  p_note text default ''
)
returns public.payment_receipts
language plpgsql security definer set search_path = ''
as $$
declare
  v_network_id uuid;
  v_currency text;
  v_result public.payment_receipts;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_store_member(p_store_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_amount_minor is null or p_amount_minor <= 0 then raise exception 'INVALID_AMOUNT'; end if;
  if length(trim(coalesce(p_receipt_number,''))) < 2 then raise exception 'RECEIPT_NUMBER_REQUIRED'; end if;
  if p_payment_method not in ('CASH','BANK_TRANSFER') then raise exception 'INVALID_PAYMENT_METHOD'; end if;
  if p_payment_method = 'BANK_TRANSFER' and length(trim(coalesce(p_transfer_reference,''))) = 0 then
    raise exception 'TRANSFER_REFERENCE_REQUIRED';
  end if;

  select s.network_id,n.currency_code into v_network_id,v_currency
  from public.stores s join public.networks n on n.id = s.network_id
  where s.id = p_store_id and s.is_active and s.archived_at is null and n.is_active;
  if v_network_id is null then raise exception 'STORE_NOT_AVAILABLE'; end if;

  insert into public.payment_receipts(
    network_id,store_id,receipt_number,amount_minor,currency_code,payment_method,
    transfer_reference,note,submitted_by
  ) values (
    v_network_id,p_store_id,trim(p_receipt_number),p_amount_minor,v_currency,p_payment_method,
    nullif(trim(coalesce(p_transfer_reference,'')),''),coalesce(p_note,''),(select auth.uid())
  ) returning * into v_result;

  return v_result;
end;
$$;

-- Confirm a receipt once, posting exactly one immutable financial income entry.
create or replace function public.review_payment_receipt(
  p_receipt_id uuid,
  p_confirm boolean,
  p_financial_account_id uuid,
  p_review_note text default null
)
returns public.payment_receipts
language plpgsql security definer set search_path = ''
as $$
declare
  v_receipt public.payment_receipts;
  v_account public.financial_accounts;
  v_entry_id uuid;
begin
  select * into v_receipt from public.payment_receipts where id = p_receipt_id for update;
  if not found then raise exception 'RECEIPT_NOT_FOUND'; end if;
  if not public.is_network_admin(v_receipt.network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if v_receipt.status <> 'PENDING' then raise exception 'RECEIPT_ALREADY_REVIEWED'; end if;

  if p_confirm then
    select * into v_account
    from public.financial_accounts
    where id = p_financial_account_id
      and network_id = v_receipt.network_id
      and is_active
      and currency_code = v_receipt.currency_code
    for update;
    if not found then raise exception 'FINANCIAL_ACCOUNT_NOT_AVAILABLE'; end if;

    insert into public.financial_entries(
      network_id,account_id,entry_type,amount_minor,currency_code,description,
      reference_type,reference_id,created_by
    ) values (
      v_receipt.network_id,v_account.id,'INCOME',v_receipt.amount_minor,
      v_receipt.currency_code,'Store payment receipt ' || v_receipt.receipt_number,
      'payment_receipt',v_receipt.id,(select auth.uid())
    ) returning id into v_entry_id;
  elsif length(trim(coalesce(p_review_note,''))) = 0 then
    raise exception 'REJECTION_REASON_REQUIRED';
  end if;

  update public.payment_receipts
  set status = case when p_confirm then 'CONFIRMED' else 'REJECTED' end,
      reviewed_by = (select auth.uid()), reviewed_at = now(),
      financial_entry_id = v_entry_id,
      note = case when p_confirm then note else concat_ws(' | ',note,trim(p_review_note)) end
  where id = p_receipt_id returning * into v_receipt;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (
    v_receipt.network_id,(select auth.uid()),
    case when p_confirm then 'PAYMENT_CONFIRMED' else 'PAYMENT_REJECTED' end,
    'payment_receipt',v_receipt.id,
    jsonb_build_object('amount_minor',v_receipt.amount_minor,'financial_entry_id',v_entry_id)
  );
  return v_receipt;
end;
$$;

-- Append-only ledgers and RPC-only writes.
create or replace function public.prevent_ledger_mutation()
returns trigger language plpgsql set search_path = ''
as $$ begin raise exception 'LEDGER_ROWS_ARE_IMMUTABLE'; end; $$;

create trigger card_inventory_movements_no_mutation
before update or delete on public.card_inventory_movements
for each row execute function public.prevent_ledger_mutation();

create trigger payment_receipts_no_delete
before delete on public.payment_receipts
for each row execute function public.prevent_ledger_mutation();

revoke insert, update, delete on public.store_card_inventory,
  public.card_inventory_movements, public.payment_receipts from authenticated;
revoke execute on all functions in schema public from public, anon;

grant execute on function public.is_network_member(uuid) to authenticated;
grant execute on function public.is_network_admin(uuid) to authenticated;
grant execute on function public.is_store_member(uuid) to authenticated;
grant execute on function public.review_store_order(uuid,boolean,text) to authenticated;
grant execute on function public.submit_store_application(uuid,text,text,text) to authenticated;
grant execute on function public.review_store_application(uuid,boolean,text) to authenticated;
grant execute on function public.submit_store_order(uuid,text,integer,bigint) to authenticated;
grant execute on function public.deliver_cards_to_store(uuid,uuid,integer,text) to authenticated;
grant execute on function public.record_store_card_sale(uuid,uuid,integer,bigint) to authenticated;
grant execute on function public.submit_payment_receipt(uuid,text,bigint,text,text,text) to authenticated;
grant execute on function public.review_payment_receipt(uuid,boolean,uuid,text) to authenticated;

commit;

-- ===== 004_financial_controls.sql =====
-- LIVE NET: balanced account transfers, immutable reversals, and balance reporting.
-- Apply after migrations 001-003 in the NEW Supabase project only.
begin;

create unique index if not exists one_reversal_per_financial_entry
on public.financial_entries(related_entry_id)
where entry_type = 'REVERSAL' and related_entry_id is not null;

create index if not exists financial_entries_network_created_idx
on public.financial_entries(network_id, created_at desc);

-- Every transfer posts an equal debit and credit in one database transaction.
create or replace function public.post_financial_transfer(
  p_source_account_id uuid,
  p_destination_account_id uuid,
  p_amount_minor bigint,
  p_description text default ''
)
returns table (out_entry_id uuid, in_entry_id uuid)
language plpgsql security definer set search_path = ''
as $$
declare
  v_source public.financial_accounts;
  v_destination public.financial_accounts;
  v_out_id uuid;
  v_in_id uuid;
  v_network_id uuid;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_amount_minor is null or p_amount_minor <= 0 then raise exception 'INVALID_AMOUNT'; end if;
  if p_source_account_id = p_destination_account_id then raise exception 'SAME_ACCOUNT_TRANSFER'; end if;

  -- Lock both rows in a stable order to reduce deadlock risk for opposite transfers.
  perform a.id from public.financial_accounts a
  where a.id in (p_source_account_id,p_destination_account_id)
  order by a.id for update;

  select * into v_source from public.financial_accounts where id = p_source_account_id;
  if not found then raise exception 'SOURCE_ACCOUNT_NOT_FOUND'; end if;

  select * into v_destination from public.financial_accounts where id = p_destination_account_id;
  if not found then raise exception 'DESTINATION_ACCOUNT_NOT_FOUND'; end if;

  v_network_id := v_source.network_id;
  if not public.is_network_admin(v_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if v_destination.network_id <> v_network_id then raise exception 'CROSS_NETWORK_TRANSFER_NOT_ALLOWED'; end if;
  if not v_source.is_active or not v_destination.is_active then raise exception 'ACCOUNT_NOT_ACTIVE'; end if;
  if v_source.currency_code <> v_destination.currency_code then raise exception 'CURRENCY_MISMATCH'; end if;

  insert into public.financial_entries(
    network_id,account_id,entry_type,amount_minor,currency_code,description,
    reference_type,created_by
  ) values (
    v_network_id,v_source.id,'TRANSFER_OUT',p_amount_minor,v_source.currency_code,
    coalesce(p_description,'Account transfer'),'account_transfer',(select auth.uid())
  ) returning id into v_out_id;

  insert into public.financial_entries(
    network_id,account_id,entry_type,amount_minor,currency_code,description,
    related_entry_id,reference_type,reference_id,created_by
  ) values (
    v_network_id,v_destination.id,'TRANSFER_IN',p_amount_minor,v_destination.currency_code,
    coalesce(p_description,'Account transfer'),v_out_id,'account_transfer',v_out_id,(select auth.uid())
  ) returning id into v_in_id;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_network_id,(select auth.uid()),'FINANCIAL_TRANSFER_POSTED','financial_transfer',v_out_id,
          jsonb_build_object('destination_account_id',v_destination.id,'amount_minor',p_amount_minor,'counter_entry_id',v_in_id));

  return query select v_out_id,v_in_id;
end;
$$;

-- Correct a posted financial entry by adding exactly one opposite entry.
-- The original row is never edited or deleted.
create or replace function public.reverse_financial_entry(
  p_entry_id uuid,
  p_reason text
)
returns public.financial_entries
language plpgsql security definer set search_path = ''
as $$
declare
  v_original public.financial_entries;
  v_result public.financial_entries;
  v_reverse_type text;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if length(trim(coalesce(p_reason,''))) < 3 then raise exception 'REVERSAL_REASON_REQUIRED'; end if;

  select * into v_original
  from public.financial_entries
  where id = p_entry_id
  for update;
  if not found then raise exception 'ENTRY_NOT_FOUND'; end if;
  if not public.is_network_admin(v_original.network_id) then raise exception 'NOT_AUTHORIZED'; end if;

  if exists (
    select 1 from public.financial_entries
    where related_entry_id = p_entry_id and entry_type = 'REVERSAL'
  ) then raise exception 'ENTRY_ALREADY_REVERSED'; end if;

  v_reverse_type := case v_original.entry_type
    when 'INCOME' then 'EXPENSE'
    when 'EXPENSE' then 'INCOME'
    when 'PERSONAL_CONTRIBUTION' then 'PERSONAL_WITHDRAWAL'
    when 'PERSONAL_WITHDRAWAL' then 'PERSONAL_CONTRIBUTION'
    else null
  end;
  if v_original.entry_type in ('TRANSFER_IN','TRANSFER_OUT') then
    raise exception 'TRANSFER_REQUIRES_PAIRED_REVERSAL';
  end if;
  if v_reverse_type is null then raise exception 'ENTRY_CANNOT_BE_REVERSED'; end if;

  insert into public.financial_entries(
    network_id,account_id,entry_type,amount_minor,currency_code,description,
    related_entry_id,reference_type,reference_id,created_by
  ) values (
    v_original.network_id,v_original.account_id,v_reverse_type,
    v_original.amount_minor,v_original.currency_code,
    'Reversal: ' || trim(p_reason),v_original.id,'reversal',v_original.id,(select auth.uid())
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_original.network_id,(select auth.uid()),'FINANCIAL_ENTRY_REVERSED',
          'financial_entry',v_original.id,
          jsonb_build_object('reversal_entry_id',v_result.id,'reason',trim(p_reason)));

  return v_result;
end;
$$;

create or replace view public.financial_account_balances
with (security_invoker = true)
as
select
  a.network_id,
  a.id as account_id,
  a.account_key,
  a.account_name,
  a.account_type,
  a.currency_code,
  coalesce(sum(
    case e.entry_type
      when 'INCOME' then e.amount_minor
      when 'TRANSFER_IN' then e.amount_minor
      when 'PERSONAL_CONTRIBUTION' then e.amount_minor
      when 'EXPENSE' then -e.amount_minor
      when 'TRANSFER_OUT' then -e.amount_minor
      when 'PERSONAL_WITHDRAWAL' then -e.amount_minor
      else 0
    end
  ),0)::bigint as balance_minor
from public.financial_accounts a
left join public.financial_entries e on e.account_id = a.id
group by a.network_id,a.id,a.account_key,a.account_name,a.account_type,a.currency_code;

grant select on public.financial_account_balances to authenticated;

revoke execute on all functions in schema public from public, anon;
grant execute on function public.is_network_member(uuid) to authenticated;
grant execute on function public.is_network_admin(uuid) to authenticated;
grant execute on function public.is_store_member(uuid) to authenticated;
grant execute on function public.review_store_order(uuid,boolean,text) to authenticated;
grant execute on function public.submit_store_application(uuid,text,text,text) to authenticated;
grant execute on function public.review_store_application(uuid,boolean,text) to authenticated;
grant execute on function public.submit_store_order(uuid,text,integer,bigint) to authenticated;
grant execute on function public.deliver_cards_to_store(uuid,uuid,integer,text) to authenticated;
grant execute on function public.record_store_card_sale(uuid,uuid,integer,bigint) to authenticated;
grant execute on function public.submit_payment_receipt(uuid,text,bigint,text,text,text) to authenticated;
grant execute on function public.review_payment_receipt(uuid,boolean,uuid,text) to authenticated;
grant execute on function public.post_financial_transfer(uuid,uuid,bigint,text) to authenticated;
grant execute on function public.reverse_financial_entry(uuid,text) to authenticated;

commit;

-- ===== 005_financial_reversal_integrity.sql =====
-- LIVE NET: correct financial reversal semantics and enforce one reversal per entry.
-- Apply after migrations 001-004 in the NEW Supabase project only.
begin;

alter table public.financial_entries
  add column if not exists reversal_of_type text;

alter table public.financial_entries
  drop constraint if exists financial_entries_reversal_type_check;

alter table public.financial_entries
  add constraint financial_entries_reversal_type_check
  check (
    (entry_type = 'REVERSAL' and reversal_of_type in
      ('INCOME','EXPENSE','PERSONAL_CONTRIBUTION','PERSONAL_WITHDRAWAL'))
    or
    (entry_type <> 'REVERSAL' and reversal_of_type is null)
  );

-- The partial unique index created in migration 004 now becomes effective:
-- every reversal is explicitly stored as entry_type='REVERSAL'.
create unique index if not exists one_reversal_per_financial_entry
on public.financial_entries(related_entry_id)
where entry_type = 'REVERSAL' and related_entry_id is not null;

create or replace function public.reverse_financial_entry(
  p_entry_id uuid,
  p_reason text
)
returns public.financial_entries
language plpgsql security definer set search_path = ''
as $$
declare
  v_original public.financial_entries;
  v_result public.financial_entries;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if length(trim(coalesce(p_reason,''))) < 3 then raise exception 'REVERSAL_REASON_REQUIRED'; end if;

  select * into v_original
  from public.financial_entries
  where id = p_entry_id
  for update;
  if not found then raise exception 'ENTRY_NOT_FOUND'; end if;
  if not public.is_network_admin(v_original.network_id) then raise exception 'NOT_AUTHORIZED'; end if;

  if v_original.entry_type in ('TRANSFER_IN','TRANSFER_OUT','REVERSAL') then
    raise exception 'ENTRY_CANNOT_BE_REVERSED_INDIVIDUALLY';
  end if;

  if exists (
    select 1 from public.financial_entries
    where related_entry_id = p_entry_id and entry_type = 'REVERSAL'
  ) then raise exception 'ENTRY_ALREADY_REVERSED'; end if;

  if v_original.entry_type not in
    ('INCOME','EXPENSE','PERSONAL_CONTRIBUTION','PERSONAL_WITHDRAWAL') then
    raise exception 'ENTRY_CANNOT_BE_REVERSED';
  end if;

  insert into public.financial_entries(
    network_id,account_id,entry_type,amount_minor,currency_code,description,
    related_entry_id,reversal_of_type,reference_type,reference_id,created_by
  ) values (
    v_original.network_id,v_original.account_id,'REVERSAL',
    v_original.amount_minor,v_original.currency_code,
    'Reversal: ' || trim(p_reason),v_original.id,v_original.entry_type,
    'reversal',v_original.id,(select auth.uid())
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_original.network_id,(select auth.uid()),'FINANCIAL_ENTRY_REVERSED',
          'financial_entry',v_original.id,
          jsonb_build_object('reversal_entry_id',v_result.id,'reason',trim(p_reason)));

  return v_result;
end;
$$;

create or replace view public.financial_account_balances
with (security_invoker = true)
as
select
  a.network_id,
  a.id as account_id,
  a.account_key,
  a.account_name,
  a.account_type,
  a.currency_code,
  coalesce(sum(
    case
      when e.entry_type = 'INCOME' then e.amount_minor
      when e.entry_type = 'TRANSFER_IN' then e.amount_minor
      when e.entry_type = 'PERSONAL_CONTRIBUTION' then e.amount_minor
      when e.entry_type = 'EXPENSE' then -e.amount_minor
      when e.entry_type = 'TRANSFER_OUT' then -e.amount_minor
      when e.entry_type = 'PERSONAL_WITHDRAWAL' then -e.amount_minor
      when e.entry_type = 'REVERSAL' and e.reversal_of_type in ('INCOME','PERSONAL_CONTRIBUTION')
        then -e.amount_minor
      when e.entry_type = 'REVERSAL' and e.reversal_of_type in ('EXPENSE','PERSONAL_WITHDRAWAL')
        then e.amount_minor
      else 0
    end
  ),0)::bigint as balance_minor
from public.financial_accounts a
left join public.financial_entries e on e.account_id = a.id
group by a.network_id,a.id,a.account_key,a.account_name,a.account_type,a.currency_code;

grant select on public.financial_account_balances to authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.is_network_member(uuid) to authenticated;
grant execute on function public.is_network_admin(uuid) to authenticated;
grant execute on function public.is_store_member(uuid) to authenticated;
grant execute on function public.review_store_order(uuid,boolean,text) to authenticated;
grant execute on function public.submit_store_application(uuid,text,text,text) to authenticated;
grant execute on function public.review_store_application(uuid,boolean,text) to authenticated;
grant execute on function public.submit_store_order(uuid,text,integer,bigint) to authenticated;
grant execute on function public.deliver_cards_to_store(uuid,uuid,integer,text) to authenticated;
grant execute on function public.record_store_card_sale(uuid,uuid,integer,bigint) to authenticated;
grant execute on function public.submit_payment_receipt(uuid,text,bigint,text,text,text) to authenticated;
grant execute on function public.review_payment_receipt(uuid,boolean,uuid,text) to authenticated;
grant execute on function public.post_financial_transfer(uuid,uuid,bigint,text) to authenticated;
grant execute on function public.reverse_financial_entry(uuid,text) to authenticated;

commit;

-- ===== 006_network_integrity_constraints.sql =====
-- LIVE NET: enforce tenant/network consistency at the database constraint layer.
-- Apply after migrations 001-005 in the NEW Supabase project only.
begin;

-- Candidate keys required by composite foreign keys. These ensure that a row's
-- network_id cannot disagree with the network of its referenced parent row.
alter table public.stores
  add constraint stores_network_id_id_uq unique (network_id,id);
alter table public.card_products
  add constraint card_products_network_id_id_uq unique (network_id,id);
alter table public.card_batches
  add constraint card_batches_network_id_id_uq unique (network_id,id);
alter table public.financial_accounts
  add constraint financial_accounts_network_id_id_uq unique (network_id,id),
  add constraint financial_accounts_network_id_id_currency_uq unique (network_id,id,currency_code);

-- Orders must belong to the same network as their store.
alter table public.orders
  add constraint orders_store_same_network_fk
  foreign key (network_id,store_id)
  references public.stores(network_id,id);

-- Products and batches cannot be mixed across networks.
alter table public.card_batches
  add constraint card_batches_product_same_network_fk
  foreign key (network_id,product_id)
  references public.card_products(network_id,id);

alter table public.card_sales
  add constraint card_sales_store_same_network_fk
  foreign key (network_id,store_id)
  references public.stores(network_id,id),
  add constraint card_sales_product_same_network_fk
  foreign key (network_id,product_id)
  references public.card_products(network_id,id);

create unique index if not exists financial_entries_network_id_uq
on public.financial_entries(network_id,id);

-- Financial entries must reference an account in the same network and currency.
alter table public.financial_entries
  add constraint financial_entries_account_same_network_currency_fk
  foreign key (network_id,account_id,currency_code)
  references public.financial_accounts(network_id,id,currency_code);

-- Store inventory, movement history and receipts are tenant-scoped at storage level.
alter table public.store_card_inventory
  add constraint store_inventory_store_same_network_fk
  foreign key (network_id,store_id)
  references public.stores(network_id,id),
  add constraint store_inventory_product_same_network_fk
  foreign key (network_id,product_id)
  references public.card_products(network_id,id);

alter table public.card_inventory_movements
  add constraint inventory_movements_store_same_network_fk
  foreign key (network_id,store_id)
  references public.stores(network_id,id),
  add constraint inventory_movements_product_same_network_fk
  foreign key (network_id,product_id)
  references public.card_products(network_id,id),
  add constraint inventory_movements_batch_same_network_fk
  foreign key (network_id,batch_id)
  references public.card_batches(network_id,id);

alter table public.payment_receipts
  add constraint payment_receipts_store_same_network_fk
  foreign key (network_id,store_id)
  references public.stores(network_id,id);

-- A payment's financial entry must belong to the same network. Currency is
-- already validated in review_payment_receipt and enforced on financial_entries.
-- Keep the existing single-column FK too, so receipt linkage remains explicit.
alter table public.payment_receipts
  add constraint payment_receipts_financial_entry_same_network_fk
  foreign key (network_id,financial_entry_id)
  references public.financial_entries(network_id,id);

-- A batch label is unique within a network, avoiding ambiguous stock batches.
create unique index if not exists card_batches_network_label_uq
on public.card_batches(network_id,lower(trim(batch_label)));

commit;

-- ===== 007_opening_balances_and_transfer_reversal.sql =====
-- LIVE NET: opening balances and atomic paired transfer reversals.
-- Apply after migrations 001-006 in the NEW Supabase project only.
begin;

-- Opening balance is a first-class immutable ledger entry.
alter table public.financial_entries
  drop constraint if exists financial_entries_entry_type_check;

alter table public.financial_entries
  add constraint financial_entries_entry_type_check
  check (entry_type in (
    'INCOME','EXPENSE','TRANSFER_IN','TRANSFER_OUT',
    'PERSONAL_CONTRIBUTION','PERSONAL_WITHDRAWAL','REVERSAL',
    'OPENING_BALANCE'
  ));

alter table public.financial_entries
  drop constraint if exists financial_entries_reversal_type_check;

alter table public.financial_entries
  add constraint financial_entries_reversal_type_check
  check (
    (entry_type = 'REVERSAL' and reversal_of_type in
      ('INCOME','EXPENSE','PERSONAL_CONTRIBUTION','PERSONAL_WITHDRAWAL',
       'TRANSFER_IN','TRANSFER_OUT','OPENING_BALANCE'))
    or
    (entry_type <> 'REVERSAL' and reversal_of_type is null)
  );

create unique index if not exists one_opening_balance_per_account
on public.financial_entries(account_id)
where entry_type = 'OPENING_BALANCE';

-- Record an opening balance once per account. Corrections must be explicit
-- reversal entries followed by a separately authorized correction workflow.
create or replace function public.record_account_opening_balance(
  p_account_id uuid,
  p_amount_minor bigint,
  p_description text default 'Opening balance'
)
returns public.financial_entries
language plpgsql security definer set search_path = ''
as $$
declare
  v_account public.financial_accounts;
  v_result public.financial_entries;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_amount_minor is null or p_amount_minor <= 0 then raise exception 'INVALID_AMOUNT'; end if;

  select * into v_account
  from public.financial_accounts
  where id = p_account_id
  for update;
  if not found then raise exception 'ACCOUNT_NOT_FOUND'; end if;
  if not public.is_network_admin(v_account.network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if not v_account.is_active then raise exception 'ACCOUNT_NOT_ACTIVE'; end if;

  if exists (
    select 1 from public.financial_entries
    where account_id = p_account_id and entry_type = 'OPENING_BALANCE'
  ) then raise exception 'OPENING_BALANCE_ALREADY_RECORDED'; end if;

  insert into public.financial_entries(
    network_id,account_id,entry_type,amount_minor,currency_code,
    description,reference_type,reference_id,created_by
  ) values (
    v_account.network_id,v_account.id,'OPENING_BALANCE',p_amount_minor,
    v_account.currency_code,coalesce(nullif(trim(p_description),''),'Opening balance'),
    'opening_balance',v_account.id,(select auth.uid())
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_account.network_id,(select auth.uid()),'ACCOUNT_OPENING_BALANCE_RECORDED',
          'financial_account',v_account.id,
          jsonb_build_object('entry_id',v_result.id,'amount_minor',p_amount_minor));

  return v_result;
end;
$$;

-- Reverse both legs of a transfer in one transaction. The supplied ID may be
-- either the debit (TRANSFER_OUT) or credit (TRANSFER_IN) entry.
create or replace function public.reverse_financial_transfer(
  p_transfer_entry_id uuid,
  p_reason text
)
returns table (source_reversal_id uuid, destination_reversal_id uuid)
language plpgsql security definer set search_path = ''
as $$
declare
  v_selected public.financial_entries;
  v_out public.financial_entries;
  v_in public.financial_entries;
  v_out_reversal uuid;
  v_in_reversal uuid;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if length(trim(coalesce(p_reason,''))) < 3 then raise exception 'REVERSAL_REASON_REQUIRED'; end if;

  select * into v_selected
  from public.financial_entries
  where id = p_transfer_entry_id
  for update;
  if not found then raise exception 'ENTRY_NOT_FOUND'; end if;
  if v_selected.entry_type not in ('TRANSFER_IN','TRANSFER_OUT') then
    raise exception 'NOT_A_TRANSFER_ENTRY';
  end if;
  if not public.is_network_admin(v_selected.network_id) then raise exception 'NOT_AUTHORIZED'; end if;

  if v_selected.entry_type = 'TRANSFER_OUT' then
    select * into v_out from public.financial_entries where id = v_selected.id;
    select * into v_in from public.financial_entries
      where entry_type = 'TRANSFER_IN' and related_entry_id = v_out.id;
  else
    select * into v_in from public.financial_entries where id = v_selected.id;
    select * into v_out from public.financial_entries where id = v_in.related_entry_id;
  end if;

  if v_out.id is null or v_in.id is null then raise exception 'TRANSFER_PAIR_NOT_FOUND'; end if;
  if v_out.network_id <> v_in.network_id or v_out.amount_minor <> v_in.amount_minor
     or v_out.currency_code <> v_in.currency_code then
    raise exception 'TRANSFER_PAIR_INTEGRITY_ERROR';
  end if;

  -- Lock both legs in deterministic ID order before checking or inserting reversals.
  perform e.id from public.financial_entries e
  where e.id in (v_out.id,v_in.id)
  order by e.id for update;

  if exists (
    select 1 from public.financial_entries
    where entry_type = 'REVERSAL' and related_entry_id in (v_out.id,v_in.id)
  ) then raise exception 'TRANSFER_ALREADY_REVERSED'; end if;

  -- Reverse the original debit with a credit to its account.
  insert into public.financial_entries(
    network_id,account_id,entry_type,amount_minor,currency_code,description,
    related_entry_id,reversal_of_type,reference_type,reference_id,created_by
  ) values (
    v_out.network_id,v_out.account_id,'REVERSAL',v_out.amount_minor,v_out.currency_code,
    'Transfer reversal: ' || trim(p_reason),v_out.id,'TRANSFER_OUT',
    'transfer_reversal',v_in.id,(select auth.uid())
  ) returning id into v_out_reversal;

  -- Reverse the original credit with a debit to its account.
  insert into public.financial_entries(
    network_id,account_id,entry_type,amount_minor,currency_code,description,
    related_entry_id,reversal_of_type,reference_type,reference_id,created_by
  ) values (
    v_in.network_id,v_in.account_id,'REVERSAL',v_in.amount_minor,v_in.currency_code,
    'Transfer reversal: ' || trim(p_reason),v_in.id,'TRANSFER_IN',
    'transfer_reversal',v_out.id,(select auth.uid())
  ) returning id into v_in_reversal;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_out.network_id,(select auth.uid()),'FINANCIAL_TRANSFER_REVERSED',
          'financial_transfer',v_out.id,
          jsonb_build_object('reason',trim(p_reason),
            'source_reversal_id',v_out_reversal,'destination_reversal_id',v_in_reversal));

  return query select v_out_reversal,v_in_reversal;
end;
$$;

create or replace view public.financial_account_balances
with (security_invoker = true)
as
select
  a.network_id,
  a.id as account_id,
  a.account_key,
  a.account_name,
  a.account_type,
  a.currency_code,
  coalesce(sum(
    case
      when e.entry_type in ('INCOME','TRANSFER_IN','PERSONAL_CONTRIBUTION','OPENING_BALANCE')
        then e.amount_minor
      when e.entry_type in ('EXPENSE','TRANSFER_OUT','PERSONAL_WITHDRAWAL')
        then -e.amount_minor
      when e.entry_type = 'REVERSAL'
        and e.reversal_of_type in ('INCOME','TRANSFER_IN','PERSONAL_CONTRIBUTION','OPENING_BALANCE')
        then -e.amount_minor
      when e.entry_type = 'REVERSAL'
        and e.reversal_of_type in ('EXPENSE','TRANSFER_OUT','PERSONAL_WITHDRAWAL')
        then e.amount_minor
      else 0
    end
  ),0)::bigint as balance_minor
from public.financial_accounts a
left join public.financial_entries e on e.account_id = a.id
group by a.network_id,a.id,a.account_key,a.account_name,a.account_type,a.currency_code;

grant select on public.financial_account_balances to authenticated;
revoke execute on function public.record_account_opening_balance(uuid,bigint,text) from public, anon;
revoke execute on function public.reverse_financial_transfer(uuid,text) from public, anon;
grant execute on function public.record_account_opening_balance(uuid,bigint,text) to authenticated;
grant execute on function public.reverse_financial_transfer(uuid,text) to authenticated;

commit;

-- ===== 008_financial_reversal_concurrency_fix.sql =====
-- LIVE NET: concurrency-safe financial reversal refinements.
-- Apply after migrations 001-007 in the NEW Supabase project only.
begin;

-- Allow an opening balance to be corrected only by an explicit immutable reversal.
create or replace function public.reverse_financial_entry(
  p_entry_id uuid,
  p_reason text
)
returns public.financial_entries
language plpgsql security definer set search_path = ''
as $$
declare
  v_original public.financial_entries;
  v_result public.financial_entries;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if length(trim(coalesce(p_reason,''))) < 3 then raise exception 'REVERSAL_REASON_REQUIRED'; end if;

  select * into v_original
  from public.financial_entries
  where id = p_entry_id;
  if not found then raise exception 'ENTRY_NOT_FOUND'; end if;
  if not public.is_network_admin(v_original.network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if v_original.entry_type in ('TRANSFER_IN','TRANSFER_OUT','REVERSAL') then
    raise exception 'ENTRY_CANNOT_BE_REVERSED_INDIVIDUALLY';
  end if;
  if v_original.entry_type not in
    ('INCOME','EXPENSE','PERSONAL_CONTRIBUTION','PERSONAL_WITHDRAWAL','OPENING_BALANCE') then
    raise exception 'ENTRY_CANNOT_BE_REVERSED';
  end if;

  -- Serialize attempts for this original ledger row.
  perform 1 from public.financial_entries where id = p_entry_id for update;

  if exists (
    select 1 from public.financial_entries
    where related_entry_id = p_entry_id and entry_type = 'REVERSAL'
  ) then raise exception 'ENTRY_ALREADY_REVERSED'; end if;

  insert into public.financial_entries(
    network_id,account_id,entry_type,amount_minor,currency_code,description,
    related_entry_id,reversal_of_type,reference_type,reference_id,created_by
  ) values (
    v_original.network_id,v_original.account_id,'REVERSAL',
    v_original.amount_minor,v_original.currency_code,
    'Reversal: ' || trim(p_reason),v_original.id,v_original.entry_type,
    'reversal',v_original.id,(select auth.uid())
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_original.network_id,(select auth.uid()),'FINANCIAL_ENTRY_REVERSED',
          'financial_entry',v_original.id,
          jsonb_build_object('reversal_entry_id',v_result.id,'reason',trim(p_reason)));

  return v_result;
end;
$$;

-- Resolve the transfer pair without taking an initial one-sided lock, then
-- acquire both row locks in stable UUID order to avoid opposite-order deadlocks.
create or replace function public.reverse_financial_transfer(
  p_transfer_entry_id uuid,
  p_reason text
)
returns table (source_reversal_id uuid, destination_reversal_id uuid)
language plpgsql security definer set search_path = ''
as $$
declare
  v_selected public.financial_entries;
  v_out public.financial_entries;
  v_in public.financial_entries;
  v_out_reversal uuid;
  v_in_reversal uuid;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if length(trim(coalesce(p_reason,''))) < 3 then raise exception 'REVERSAL_REASON_REQUIRED'; end if;

  select * into v_selected from public.financial_entries where id = p_transfer_entry_id;
  if not found then raise exception 'ENTRY_NOT_FOUND'; end if;
  if v_selected.entry_type not in ('TRANSFER_IN','TRANSFER_OUT') then
    raise exception 'NOT_A_TRANSFER_ENTRY';
  end if;
  if not public.is_network_admin(v_selected.network_id) then raise exception 'NOT_AUTHORIZED'; end if;

  if v_selected.entry_type = 'TRANSFER_OUT' then
    select * into v_out from public.financial_entries where id = v_selected.id;
    select * into v_in from public.financial_entries
      where entry_type = 'TRANSFER_IN' and related_entry_id = v_out.id;
  else
    select * into v_in from public.financial_entries where id = v_selected.id;
    select * into v_out from public.financial_entries where id = v_in.related_entry_id;
  end if;

  if v_out.id is null or v_in.id is null then raise exception 'TRANSFER_PAIR_NOT_FOUND'; end if;
  if v_out.network_id <> v_in.network_id or v_out.amount_minor <> v_in.amount_minor
     or v_out.currency_code <> v_in.currency_code then
    raise exception 'TRANSFER_PAIR_INTEGRITY_ERROR';
  end if;

  perform e.id from public.financial_entries e
  where e.id in (v_out.id,v_in.id)
  order by e.id for update;

  -- Re-read after locking to ensure the selected pair is still intact.
  select * into v_out from public.financial_entries where id = v_out.id;
  select * into v_in from public.financial_entries where id = v_in.id;

  if exists (
    select 1 from public.financial_entries
    where entry_type = 'REVERSAL' and related_entry_id in (v_out.id,v_in.id)
  ) then raise exception 'TRANSFER_ALREADY_REVERSED'; end if;

  insert into public.financial_entries(
    network_id,account_id,entry_type,amount_minor,currency_code,description,
    related_entry_id,reversal_of_type,reference_type,reference_id,created_by
  ) values (
    v_out.network_id,v_out.account_id,'REVERSAL',v_out.amount_minor,v_out.currency_code,
    'Transfer reversal: ' || trim(p_reason),v_out.id,'TRANSFER_OUT',
    'transfer_reversal',v_in.id,(select auth.uid())
  ) returning id into v_out_reversal;

  insert into public.financial_entries(
    network_id,account_id,entry_type,amount_minor,currency_code,description,
    related_entry_id,reversal_of_type,reference_type,reference_id,created_by
  ) values (
    v_in.network_id,v_in.account_id,'REVERSAL',v_in.amount_minor,v_in.currency_code,
    'Transfer reversal: ' || trim(p_reason),v_in.id,'TRANSFER_IN',
    'transfer_reversal',v_out.id,(select auth.uid())
  ) returning id into v_in_reversal;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_out.network_id,(select auth.uid()),'FINANCIAL_TRANSFER_REVERSED',
          'financial_transfer',v_out.id,
          jsonb_build_object('reason',trim(p_reason),
            'source_reversal_id',v_out_reversal,'destination_reversal_id',v_in_reversal));

  return query select v_out_reversal,v_in_reversal;
end;
$$;

revoke execute on function public.reverse_financial_entry(uuid,text) from public, anon;
revoke execute on function public.reverse_financial_transfer(uuid,text) from public, anon;
grant execute on function public.reverse_financial_entry(uuid,text) to authenticated;
grant execute on function public.reverse_financial_transfer(uuid,text) to authenticated;

commit;

-- ===== 009_network_currency_integrity.sql =====
-- LIVE NET: enforce one currency per network across financial operations.
-- Apply after migrations 001-008 in the NEW Supabase project only.
begin;

alter table public.networks
  add constraint networks_id_currency_uq unique (id,currency_code);

alter table public.card_products
  add constraint card_products_network_id_currency_uq unique (network_id,id,currency_code),
  add constraint card_products_network_currency_fk
    foreign key (network_id,currency_code)
    references public.networks(id,currency_code);

alter table public.financial_accounts
  add constraint financial_accounts_network_currency_fk
    foreign key (network_id,currency_code)
    references public.networks(id,currency_code);

alter table public.payment_receipts
  add constraint payment_receipts_network_id_currency_uq unique (network_id,id,currency_code),
  add constraint payment_receipts_network_currency_fk
    foreign key (network_id,currency_code)
    references public.networks(id,currency_code);

commit;

-- ===== 010_secure_sync_event_feed.sql =====
-- LIVE NET: server-generated, admin-scoped incremental synchronization feed.
-- Apply after migrations 001-009 in the NEW Supabase project only.
begin;

-- A network member must not be able to read the raw network-wide event stream.
drop policy if exists sync_events_member_read on public.sync_events;
create policy sync_events_admin_read on public.sync_events
for select to authenticated
using (public.is_network_admin(network_id));
revoke select on public.sync_events from authenticated;

-- Events are generated from committed business-table changes, never accepted
-- as arbitrary JSON writes from an Android client.
create or replace function public.capture_sync_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row jsonb;
  v_network_id uuid;
  v_entity_id uuid;
  v_actor_id uuid;
  v_operation text;
begin
  if tg_op = 'DELETE' then
    return old;
  end if;

  v_row := to_jsonb(new);
  v_network_id := nullif(v_row ->> 'network_id','')::uuid;
  v_entity_id := nullif(v_row ->> 'id','')::uuid;
  v_actor_id := coalesce(
    (select auth.uid()),
    nullif(v_row ->> 'created_by','')::uuid,
    nullif(v_row ->> 'submitted_by','')::uuid,
    nullif(v_row ->> 'reviewed_by','')::uuid,
    nullif(v_row ->> 'updated_by','')::uuid,
    nullif(v_row ->> 'user_id','')::uuid
  );

  if v_network_id is null or v_entity_id is null then
    raise exception 'SYNC_EVENT_MISSING_ENTITY_CONTEXT';
  end if;
  if v_actor_id is null then
    raise exception 'SYNC_EVENT_MISSING_ACTOR';
  end if;

  v_operation := case when tg_op = 'INSERT' then 'INSERT' else 'UPDATE' end;

  insert into public.sync_events(
    network_id,entity_type,entity_id,operation,payload,
    actor_user_id,client_event_id
  ) values (
    v_network_id,tg_table_name,v_entity_id,v_operation,v_row,
    v_actor_id,gen_random_uuid()
  );

  return new;
end;
$$;

-- Install only on tables whose rows are meaningful sync entities.
drop trigger if exists sync_capture_stores on public.stores;
create trigger sync_capture_stores after insert or update on public.stores
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_store_applications on public.store_applications;
create trigger sync_capture_store_applications after insert or update on public.store_applications
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_orders on public.orders;
create trigger sync_capture_orders after insert or update on public.orders
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_card_products on public.card_products;
create trigger sync_capture_card_products after insert or update on public.card_products
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_card_batches on public.card_batches;
create trigger sync_capture_card_batches after insert or update on public.card_batches
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_card_sales on public.card_sales;
create trigger sync_capture_card_sales after insert or update on public.card_sales
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_financial_accounts on public.financial_accounts;
create trigger sync_capture_financial_accounts after insert or update on public.financial_accounts
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_financial_entries on public.financial_entries;
create trigger sync_capture_financial_entries after insert on public.financial_entries
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_store_card_inventory on public.store_card_inventory;
create trigger sync_capture_store_card_inventory after insert or update on public.store_card_inventory
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_card_inventory_movements on public.card_inventory_movements;
create trigger sync_capture_card_inventory_movements after insert on public.card_inventory_movements
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_payment_receipts on public.payment_receipts;
create trigger sync_capture_payment_receipts after insert or update on public.payment_receipts
for each row execute function public.capture_sync_event();

-- Cursor-based incremental pull. Cursor is (created_at,id) to avoid skipping
-- rows sharing the same timestamp. Only active network administrators may call it.
create or replace function public.pull_network_sync_events(
  p_network_id uuid,
  p_after_created_at timestamptz default '-infinity',
  p_after_event_id uuid default '00000000-0000-0000-0000-000000000000',
  p_limit integer default 200
)
returns setof public.sync_events
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'INVALID_SYNC_PAGE_SIZE';
  end if;

  return query
  select e.*
  from public.sync_events e
  where e.network_id = p_network_id
    and (e.created_at,e.id) > (coalesce(p_after_created_at,'-infinity'::timestamptz),coalesce(p_after_event_id,'00000000-0000-0000-0000-000000000000'::uuid))
  order by e.created_at,e.id
  limit p_limit;
end;
$$;

revoke execute on function public.capture_sync_event() from public, anon, authenticated;
revoke execute on function public.pull_network_sync_events(uuid,timestamptz,uuid,integer) from public, anon;
grant execute on function public.pull_network_sync_events(uuid,timestamptz,uuid,integer) to authenticated;

commit;

-- ===== 011_admin_setup_workflows.sql =====
-- LIVE NET: administrator-only setup RPCs for financial accounts and card catalog.
-- Apply after migrations 001-010 in the NEW Supabase project only.
begin;

-- Settings rows use network_id as their entity identity (rather than id).
create or replace function public.capture_sync_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row jsonb;
  v_network_id uuid;
  v_entity_id uuid;
  v_actor_id uuid;
  v_operation text;
begin
  if tg_op = 'DELETE' then return old; end if;
  v_row := to_jsonb(new);
  v_network_id := nullif(v_row ->> 'network_id','')::uuid;
  v_entity_id := coalesce(
    nullif(v_row ->> 'id','')::uuid,
    nullif(v_row ->> 'network_id','')::uuid
  );
  v_actor_id := coalesce(
    (select auth.uid()),
    nullif(v_row ->> 'created_by','')::uuid,
    nullif(v_row ->> 'submitted_by','')::uuid,
    nullif(v_row ->> 'reviewed_by','')::uuid,
    nullif(v_row ->> 'updated_by','')::uuid,
    nullif(v_row ->> 'user_id','')::uuid
  );
  if v_network_id is null or v_entity_id is null then
    raise exception 'SYNC_EVENT_MISSING_ENTITY_CONTEXT';
  end if;
  if v_actor_id is null then raise exception 'SYNC_EVENT_MISSING_ACTOR'; end if;
  v_operation := case when tg_op = 'INSERT' then 'INSERT' else 'UPDATE' end;

  insert into public.sync_events(
    network_id,entity_type,entity_id,operation,payload,actor_user_id,client_event_id
  ) values (
    v_network_id,tg_table_name,v_entity_id,v_operation,v_row,v_actor_id,gen_random_uuid()
  );
  return new;
end;
$$;

drop trigger if exists sync_capture_network_settings on public.network_settings;
create trigger sync_capture_network_settings after insert or update on public.network_settings
for each row execute function public.capture_sync_event();

create or replace function public.create_financial_account(
  p_network_id uuid,
  p_account_key text,
  p_account_name text,
  p_account_type text,
  p_owner_user_id uuid default null
)
returns public.financial_accounts
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network public.networks;
  v_result public.financial_accounts;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if length(trim(coalesce(p_account_key,''))) < 2
     or length(trim(coalesce(p_account_name,''))) < 2 then
    raise exception 'ACCOUNT_KEY_AND_NAME_REQUIRED';
  end if;
  if p_account_type not in ('cashbox','bank','network_fund','personal') then
    raise exception 'INVALID_ACCOUNT_TYPE';
  end if;

  select * into v_network from public.networks
  where id = p_network_id and is_active;
  if not found then raise exception 'NETWORK_NOT_ACTIVE'; end if;

  if p_account_type = 'personal' and p_owner_user_id is null then
    raise exception 'PERSONAL_ACCOUNT_OWNER_REQUIRED';
  end if;
  if p_owner_user_id is not null and not exists (
    select 1 from public.network_members
    where network_id = p_network_id and user_id = p_owner_user_id
  ) then raise exception 'ACCOUNT_OWNER_NOT_NETWORK_MEMBER'; end if;

  insert into public.financial_accounts(
    network_id,account_key,account_name,account_type,owner_user_id,currency_code
  ) values (
    p_network_id,trim(p_account_key),trim(p_account_name),p_account_type,
    p_owner_user_id,v_network.currency_code
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'FINANCIAL_ACCOUNT_CREATED',
          'financial_account',v_result.id,
          jsonb_build_object('account_key',v_result.account_key,'account_type',v_result.account_type));
  return v_result;
end;
$$;

create or replace function public.create_card_product(
  p_network_id uuid,
  p_name text,
  p_denomination_minor bigint
)
returns public.card_products
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network public.networks;
  v_result public.card_products;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if length(trim(coalesce(p_name,''))) < 2 then raise exception 'PRODUCT_NAME_REQUIRED'; end if;
  if p_denomination_minor is null or p_denomination_minor <= 0 then
    raise exception 'INVALID_DENOMINATION';
  end if;

  select * into v_network from public.networks
  where id = p_network_id and is_active;
  if not found then raise exception 'NETWORK_NOT_ACTIVE'; end if;

  insert into public.card_products(network_id,name,denomination_minor,currency_code)
  values (p_network_id,trim(p_name),p_denomination_minor,v_network.currency_code)
  returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'CARD_PRODUCT_CREATED',
          'card_product',v_result.id,
          jsonb_build_object('denomination_minor',p_denomination_minor));
  return v_result;
end;
$$;

create or replace function public.create_card_batch(
  p_network_id uuid,
  p_product_id uuid,
  p_batch_label text,
  p_quantity integer,
  p_unit_cost_minor bigint default 0
)
returns public.card_batches
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result public.card_batches;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if length(trim(coalesce(p_batch_label,''))) < 1 then raise exception 'BATCH_LABEL_REQUIRED'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'INVALID_BATCH_QUANTITY'; end if;
  if p_unit_cost_minor is null or p_unit_cost_minor < 0 then raise exception 'INVALID_UNIT_COST'; end if;
  if not exists (
    select 1 from public.card_products
    where id = p_product_id and network_id = p_network_id and is_active
  ) then raise exception 'PRODUCT_NOT_AVAILABLE'; end if;

  insert into public.card_batches(
    network_id,product_id,batch_label,quantity_received,quantity_remaining,
    unit_cost_minor,created_by
  ) values (
    p_network_id,p_product_id,trim(p_batch_label),p_quantity,p_quantity,
    p_unit_cost_minor,(select auth.uid())
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'CARD_BATCH_CREATED',
          'card_batch',v_result.id,
          jsonb_build_object('product_id',p_product_id,'quantity',p_quantity));
  return v_result;
end;
$$;

create or replace function public.update_network_settings(
  p_network_id uuid,
  p_maintenance_fund_percent numeric
)
returns public.network_settings
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result public.network_settings;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_maintenance_fund_percent is null
     or p_maintenance_fund_percent < 0 or p_maintenance_fund_percent > 100 then
    raise exception 'INVALID_MAINTENANCE_PERCENT';
  end if;

  insert into public.network_settings(network_id,maintenance_fund_percent,updated_by,updated_at)
  values (p_network_id,p_maintenance_fund_percent,(select auth.uid()),now())
  on conflict (network_id) do update
    set maintenance_fund_percent = excluded.maintenance_fund_percent,
        updated_by = excluded.updated_by,
        updated_at = excluded.updated_at
  returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'NETWORK_SETTINGS_UPDATED',
          'network_settings',p_network_id,
          jsonb_build_object('maintenance_fund_percent',p_maintenance_fund_percent));
  return v_result;
end;
$$;

revoke execute on function public.capture_sync_event() from public, anon, authenticated;
revoke execute on function public.create_financial_account(uuid,text,text,text,uuid) from public, anon;
revoke execute on function public.create_card_product(uuid,text,bigint) from public, anon;
revoke execute on function public.create_card_batch(uuid,uuid,text,integer,bigint) from public, anon;
revoke execute on function public.update_network_settings(uuid,numeric) from public, anon;
grant execute on function public.create_financial_account(uuid,text,text,text,uuid) to authenticated;
grant execute on function public.create_card_product(uuid,text,bigint) to authenticated;
grant execute on function public.create_card_batch(uuid,uuid,text,integer,bigint) to authenticated;
grant execute on function public.update_network_settings(uuid,numeric) to authenticated;

commit;

-- ===== 012_store_inventory_sync_identity.sql =====
-- LIVE NET: give store inventory rows a stable sync identity.
-- The business key remains (store_id, product_id); this UUID is for event identity.
-- Apply after migrations 001-011 in the NEW Supabase project only.
begin;

alter table public.store_card_inventory
  add column id uuid not null default gen_random_uuid();

alter table public.store_card_inventory
  add constraint store_card_inventory_id_uq unique (id);

commit;

-- ===== 013_first_admin_bootstrap.sql =====
-- LIVE NET: safe one-time first-network and first-administrator bootstrap.
-- The first authenticated account can claim setup exactly once; concurrent claims serialize.
-- Apply after migrations 001-012 in the NEW, EMPTY Supabase project only.
begin;

create or replace function public.bootstrap_first_network(
  p_network_name text,
  p_currency_code text,
  p_timezone text default 'Asia/Riyadh'
)
returns public.networks
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := (select auth.uid());
  v_network public.networks;
  v_currency text := upper(trim(coalesce(p_currency_code,'')));
  v_timezone text := trim(coalesce(p_timezone,''));
begin
  if v_user_id is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if length(trim(coalesce(p_network_name,''))) < 2 then
    raise exception 'NETWORK_NAME_REQUIRED';
  end if;
  if v_currency !~ '^[A-Z]{3}$' then
    raise exception 'VALID_THREE_LETTER_CURRENCY_REQUIRED';
  end if;
  if v_timezone = '' or not exists (
    select 1 from pg_catalog.pg_timezone_names where name = v_timezone
  ) then
    raise exception 'INVALID_TIMEZONE';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('livenet:first-network-bootstrap'));

  if exists (select 1 from public.networks) then
    raise exception 'NETWORK_ALREADY_INITIALIZED';
  end if;

  if not exists (select 1 from public.user_profiles where user_id = v_user_id) then
    raise exception 'USER_PROFILE_NOT_READY';
  end if;

  insert into public.networks(name,currency_code,timezone)
  values (trim(p_network_name),v_currency,v_timezone)
  returning * into v_network;

  insert into public.network_members(network_id,user_id,member_role)
  values (v_network.id,v_user_id,'admin');

  update public.user_profiles
  set role = 'admin', is_active = true, updated_at = now()
  where user_id = v_user_id;

  insert into public.network_settings(network_id,maintenance_fund_percent,updated_by)
  values (v_network.id,0,v_user_id);

  -- Create the two network-owned base accounts only. Personal accounts are
  -- intentionally created later after their respective owners are selected.
  insert into public.financial_accounts(
    network_id,account_key,account_name,account_type,owner_user_id,currency_code
  ) values
    (v_network.id,'MAIN_CASHBOX','الصندوق الرئيسي','cashbox',null,v_currency),
    (v_network.id,'MAINTENANCE_FUND','صندوق الصيانة والتطوير','network_fund',null,v_currency);

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (
    v_network.id,v_user_id,'FIRST_NETWORK_BOOTSTRAPPED','network',v_network.id,
    jsonb_build_object('currency_code',v_currency,'timezone',v_timezone)
  );

  return v_network;
end;
$$;

revoke execute on function public.bootstrap_first_network(text,text,text) from public, anon;
grant execute on function public.bootstrap_first_network(text,text,text) to authenticated;

commit;

-- ===== 014_store_management_rpcs.sql =====
-- LIVE NET: idempotent administrator store creation and archival RPCs.
-- Local UUIDs are preserved so offline outbox replay can safely retry.
-- Apply after migrations 001-013 in the NEW Supabase project only.
begin;

create or replace function public.create_network_store(
  p_network_id uuid,
  p_store_id uuid,
  p_name text,
  p_contact_name text default '',
  p_phone text default ''
)
returns public.stores
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result public.stores;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_store_id is null then raise exception 'STORE_ID_REQUIRED'; end if;
  if length(trim(coalesce(p_name,''))) < 2 then raise exception 'STORE_NAME_REQUIRED'; end if;

  select * into v_result from public.stores
  where id = p_store_id and network_id = p_network_id;
  if found then return v_result; end if;

  insert into public.stores(
    id,network_id,name,contact_name,phone,created_by
  ) values (
    p_store_id,p_network_id,trim(p_name),trim(coalesce(p_contact_name,'')),
    trim(coalesce(p_phone,'')),(select auth.uid())
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'STORE_CREATED','store',v_result.id,
          jsonb_build_object('name',v_result.name));
  return v_result;
end;
$$;

create or replace function public.archive_network_store(
  p_network_id uuid,
  p_store_id uuid
)
returns public.stores
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result public.stores;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;

  -- Make retries idempotent: only the first archive transition writes an audit row.
  update public.stores
  set is_active = false, archived_at = coalesce(archived_at,now())
  where id = p_store_id and network_id = p_network_id
    and (is_active or archived_at is null)
  returning * into v_result;

  if not found then
    select * into v_result from public.stores
    where id = p_store_id and network_id = p_network_id;
    if not found then raise exception 'STORE_NOT_FOUND'; end if;
    return v_result;
  end if;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'STORE_ARCHIVED','store',v_result.id,'{}'::jsonb);
  return v_result;
end;
$$;

revoke execute on function public.create_network_store(uuid,uuid,text,text,text) from public, anon;
revoke execute on function public.archive_network_store(uuid,uuid) from public, anon;
grant execute on function public.create_network_store(uuid,uuid,text,text,text) to authenticated;
grant execute on function public.archive_network_store(uuid,uuid) to authenticated;

commit;

-- ===== 015_idempotent_store_order_submission.sql =====
-- LIVE NET migration 015: idempotent store-order submission.
-- Apply after migrations 001-014 on the NEW Supabase project only.
begin;

alter table public.orders
  add column if not exists client_request_id uuid;

create unique index if not exists orders_network_client_request_uidx
  on public.orders(network_id, client_request_id)
  where client_request_id is not null;

create or replace function public.submit_store_order_idempotent(
  p_store_id uuid,
  p_client_request_id uuid,
  p_item_description text,
  p_quantity integer,
  p_total_minor bigint default 0
)
returns public.orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network_id uuid;
  v_result public.orders;
  v_user_id uuid := (select auth.uid());
begin
  if v_user_id is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_client_request_id is null then raise exception 'CLIENT_REQUEST_ID_REQUIRED'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'INVALID_QUANTITY'; end if;
  if p_total_minor is null or p_total_minor < 0 then raise exception 'INVALID_TOTAL'; end if;
  if length(trim(coalesce(p_item_description,''))) < 1 then
    raise exception 'ITEM_DESCRIPTION_REQUIRED';
  end if;

  select s.network_id into v_network_id
  from public.stores s
  where s.id = p_store_id and s.is_active and s.archived_at is null;

  if v_network_id is null then raise exception 'STORE_NOT_AVAILABLE'; end if;
  if not public.is_store_member(p_store_id) then raise exception 'NOT_AUTHORIZED'; end if;

  insert into public.orders(
    network_id, store_id, created_by, item_description, quantity,
    total_minor, client_request_id
  ) values (
    v_network_id, p_store_id, v_user_id, trim(p_item_description),
    p_quantity, p_total_minor, p_client_request_id
  )
  on conflict (network_id, client_request_id)
    where client_request_id is not null
  do nothing
  returning * into v_result;

  if not found then
    select * into v_result
    from public.orders
    where network_id = v_network_id
      and client_request_id = p_client_request_id
    for update;

    if not found then raise exception 'ORDER_RETRY_LOOKUP_FAILED'; end if;

    if v_result.store_id <> p_store_id
       or v_result.created_by <> v_user_id
       or v_result.item_description <> trim(p_item_description)
       or v_result.quantity <> p_quantity
       or v_result.total_minor <> p_total_minor then
      raise exception 'CLIENT_REQUEST_ID_CONFLICT';
    end if;

    return v_result;
  end if;

  insert into public.audit_log(
    network_id, actor_user_id, action, entity_type, entity_id, details
  ) values (
    v_network_id, v_user_id, 'ORDER_SUBMITTED', 'order', v_result.id,
    jsonb_build_object(
      'quantity', p_quantity,
      'total_minor', p_total_minor,
      'client_request_id', p_client_request_id
    )
  );

  return v_result;
end;
$$;

revoke all on function public.submit_store_order_idempotent(uuid,uuid,text,integer,bigint)
  from public, anon;
grant execute on function public.submit_store_order_idempotent(uuid,uuid,text,integer,bigint)
  to authenticated;

commit;

-- ===== 016_store_network_discovery.sql =====
-- LIVE NET migration 016: authenticated discovery of active networks.
-- Allows pending accounts to submit a store application without granting table-wide network reads.
begin;

create or replace function public.list_active_networks()
returns table(network_id uuid, network_name text, currency_code text)
language sql
stable
security definer
set search_path = ''
as $$
  select n.id, n.name, n.currency_code
  from public.networks n
  where n.is_active
  order by n.name, n.created_at;
$$;

revoke all on function public.list_active_networks() from public, anon;
grant execute on function public.list_active_networks() to authenticated;

commit;

-- ===== 017_financial_entry_posting.sql =====
-- LIVE NET migration 017: idempotent, validated financial ledger posting.
-- All financial writes remain server-side and append-only.
begin;

create unique index if not exists financial_entries_client_reference_unique
on public.financial_entries(network_id, reference_id)
where reference_type = 'client_entry' and reference_id is not null;

create or replace function public.post_financial_entry(
  p_account_id uuid,
  p_entry_type text,
  p_amount_minor bigint,
  p_description text,
  p_client_entry_id uuid
)
returns public.financial_entries
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.financial_accounts;
  v_result public.financial_entries;
  v_existing public.financial_entries;
begin
  if (select auth.uid()) is null then
    raise exception 'AUTHENTICATION_REQUIRED';
  end if;
  if p_amount_minor is null or p_amount_minor <= 0 then
    raise exception 'INVALID_AMOUNT';
  end if;
  if p_entry_type is null or p_entry_type not in ('INCOME','EXPENSE','PERSONAL_CONTRIBUTION','PERSONAL_WITHDRAWAL') then
    raise exception 'INVALID_FINANCIAL_ENTRY_TYPE';
  end if;
  if p_client_entry_id is null then
    raise exception 'CLIENT_ENTRY_ID_REQUIRED';
  end if;
  if length(trim(coalesce(p_description,''))) < 2 then
    raise exception 'DESCRIPTION_REQUIRED';
  end if;

  select * into v_account
  from public.financial_accounts
  where id = p_account_id
  for update;
  if not found then raise exception 'ACCOUNT_NOT_FOUND'; end if;
  if not public.is_network_admin(v_account.network_id) then
    raise exception 'NOT_AUTHORIZED';
  end if;
  if not v_account.is_active then raise exception 'ACCOUNT_NOT_ACTIVE'; end if;

  if v_account.account_type = 'personal'
     and p_entry_type not in ('PERSONAL_CONTRIBUTION','PERSONAL_WITHDRAWAL') then
    raise exception 'PERSONAL_ACCOUNT_ENTRY_TYPE_REQUIRED';
  end if;
  if v_account.account_type <> 'personal'
     and p_entry_type in ('PERSONAL_CONTRIBUTION','PERSONAL_WITHDRAWAL') then
    raise exception 'PERSONAL_ENTRY_REQUIRES_PERSONAL_ACCOUNT';
  end if;

  select * into v_existing
  from public.financial_entries
  where network_id = v_account.network_id
    and reference_type = 'client_entry'
    and reference_id = p_client_entry_id;
  if found then
    if v_existing.created_by <> (select auth.uid())
       or v_existing.account_id <> p_account_id
       or v_existing.entry_type <> p_entry_type
       or v_existing.amount_minor <> p_amount_minor
       or v_existing.description <> trim(p_description) then
      raise exception 'CLIENT_ENTRY_ID_REUSED_WITH_DIFFERENT_DATA';
    end if;
    return v_existing;
  end if;

  insert into public.financial_entries(
    network_id, account_id, entry_type, amount_minor, currency_code,
    description, reference_type, reference_id, created_by
  ) values (
    v_account.network_id, v_account.id, p_entry_type, p_amount_minor,
    v_account.currency_code, trim(p_description), 'client_entry',
    p_client_entry_id, (select auth.uid())
  )
  on conflict (network_id, reference_id)
    where reference_type = 'client_entry' and reference_id is not null
  do nothing
  returning * into v_result;

  if not found then
    select * into v_existing
    from public.financial_entries
    where network_id = v_account.network_id
      and reference_type = 'client_entry'
      and reference_id = p_client_entry_id;
    if not found then raise exception 'CLIENT_ENTRY_RETRY_LOOKUP_FAILED'; end if;
    if v_existing.created_by <> (select auth.uid())
       or v_existing.account_id <> p_account_id
       or v_existing.entry_type <> p_entry_type
       or v_existing.amount_minor <> p_amount_minor
       or v_existing.description <> trim(p_description) then
      raise exception 'CLIENT_ENTRY_ID_REUSED_WITH_DIFFERENT_DATA';
    end if;
    return v_existing;
  end if;

  insert into public.audit_log(
    network_id, actor_user_id, action, entity_type, entity_id, details
  ) values (
    v_account.network_id, (select auth.uid()), 'FINANCIAL_ENTRY_POSTED',
    'financial_entry', v_result.id,
    jsonb_build_object(
      'account_id', v_account.id,
      'entry_type', p_entry_type,
      'amount_minor', p_amount_minor,
      'client_entry_id', p_client_entry_id
    )
  );

  return v_result;
end;
$$;

revoke execute on function public.post_financial_entry(uuid,text,bigint,text,uuid) from public, anon;
grant execute on function public.post_financial_entry(uuid,text,bigint,text,uuid) to authenticated;

commit;

-- ===== 018_maintenance_profit_allocation.sql =====
-- LIVE NET migration 018: period-based allocation of realized network profit.
-- Allocation is explicit at period close; it never assumes an equal personal split.
begin;

create table if not exists public.maintenance_fund_allocations (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  period_start date not null,
  period_end date not null,
  profit_minor bigint not null,
  allocation_percent numeric(5,2) not null check (allocation_percent >= 0 and allocation_percent <= 100),
  amount_minor bigint not null check (amount_minor >= 0),
  source_account_id uuid not null references public.financial_accounts(id) on delete restrict,
  destination_account_id uuid not null references public.financial_accounts(id) on delete restrict,
  transfer_out_entry_id uuid references public.financial_entries(id) on delete restrict,
  transfer_in_entry_id uuid references public.financial_entries(id) on delete restrict,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  check (period_end >= period_start),
  unique (network_id, period_start, period_end)
);

alter table public.maintenance_fund_allocations enable row level security;
drop policy if exists maintenance_allocations_admin_read on public.maintenance_fund_allocations;
create policy maintenance_allocations_admin_read
on public.maintenance_fund_allocations for select to authenticated
using (public.is_network_admin(network_id));
grant select on public.maintenance_fund_allocations to authenticated;

create or replace function public.allocate_maintenance_fund_profit(
  p_network_id uuid,
  p_period_start date,
  p_period_end date
)
returns public.maintenance_fund_allocations
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_percent numeric(5,2);
  v_profit numeric;
  v_timezone text;
  v_amount bigint;
  v_source public.financial_accounts;
  v_destination public.financial_accounts;
  v_out_id uuid;
  v_in_id uuid;
  v_result public.maintenance_fund_allocations;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_period_start is null or p_period_end is null or p_period_end < p_period_start then
    raise exception 'INVALID_ALLOCATION_PERIOD';
  end if;

  -- Serialize all allocation attempts for a network so overlapping ranges cannot race.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_network_id::text || ':maintenance-allocation', 0)
  );

  select maintenance_fund_percent into v_percent
  from public.network_settings
  where network_id = p_network_id
  for update;
  if not found then raise exception 'NETWORK_SETTINGS_NOT_FOUND'; end if;

  select timezone into v_timezone
  from public.networks
  where id = p_network_id and is_active;
  if not found then raise exception 'NETWORK_NOT_ACTIVE'; end if;

  if p_period_end >= (now() at time zone v_timezone)::date then
    raise exception 'MAINTENANCE_PERIOD_NOT_CLOSED';
  end if;

  if exists (
    select 1 from public.maintenance_fund_allocations
    where network_id = p_network_id
      and period_start <= p_period_end
      and period_end >= p_period_start
  ) then raise exception 'MAINTENANCE_PERIOD_OVERLAPS_EXISTING_ALLOCATION'; end if;

  select * into v_source
  from public.financial_accounts
  where network_id = p_network_id and account_key = 'MAIN_CASHBOX' and is_active
  for update;
  if not found then raise exception 'MAIN_CASHBOX_NOT_AVAILABLE'; end if;

  select * into v_destination
  from public.financial_accounts
  where network_id = p_network_id and account_key = 'MAINTENANCE_FUND' and is_active
  for update;
  if not found then raise exception 'MAINTENANCE_FUND_NOT_AVAILABLE'; end if;

  if v_source.currency_code <> v_destination.currency_code then
    raise exception 'CURRENCY_MISMATCH';
  end if;

  select coalesce(sum(
    case
      when e.entry_type = 'INCOME' then e.amount_minor
      when e.entry_type = 'EXPENSE' then -e.amount_minor
      when e.entry_type = 'REVERSAL' and e.reversal_of_type = 'INCOME' then -e.amount_minor
      when e.entry_type = 'REVERSAL' and e.reversal_of_type = 'EXPENSE' then e.amount_minor
      else 0
    end
  ),0)
  into v_profit
  from public.financial_entries e
  where e.network_id = p_network_id
    and e.created_at >= (p_period_start::timestamp at time zone v_timezone)
    and e.created_at < ((p_period_end + 1)::timestamp at time zone v_timezone)
    and e.account_id in (
      select a.id from public.financial_accounts a
      where a.network_id = p_network_id and a.account_type in ('cashbox','bank','network_fund')
    );

  v_amount := greatest(0, round(greatest(v_profit,0) * v_percent / 100)::bigint);

  if v_amount > 0 then
    if (select b.balance_minor from public.financial_account_balances b where b.account_id = v_source.id) < v_amount then
      raise exception 'INSUFFICIENT_MAIN_CASHBOX_BALANCE';
    end if;
    select t.out_entry_id, t.in_entry_id
    into v_out_id, v_in_id
    from public.post_financial_transfer(
      v_source.id, v_destination.id, v_amount,
      'مخصص الصيانة والتطوير للفترة ' || p_period_start::text || ' إلى ' || p_period_end::text
    ) t;
  end if;

  insert into public.maintenance_fund_allocations(
    network_id,period_start,period_end,profit_minor,allocation_percent,amount_minor,
    source_account_id,destination_account_id,transfer_out_entry_id,transfer_in_entry_id,created_by
  ) values (
    p_network_id,p_period_start,p_period_end,v_profit::bigint,v_percent,v_amount,
    v_source.id,v_destination.id,v_out_id,v_in_id,(select auth.uid())
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (
    p_network_id,(select auth.uid()),'MAINTENANCE_FUND_ALLOCATED','maintenance_fund_allocation',v_result.id,
    jsonb_build_object('period_start',p_period_start,'period_end',p_period_end,
      'profit_minor',v_profit,'allocation_percent',v_percent,'amount_minor',v_amount)
  );

  return v_result;
end;
$$;

revoke execute on function public.allocate_maintenance_fund_profit(uuid,date,date) from public, anon;
grant execute on function public.allocate_maintenance_fund_profit(uuid,date,date) to authenticated;

commit;

-- ===== 019_store_portal_read_policies.sql =====
-- LIVE NET migration 019: scoped read access required by the store portal.
begin;

drop policy if exists networks_read_store_member on public.networks;
create policy networks_read_store_member
on public.networks for select to authenticated
using (
  exists (
    select 1 from public.stores s
    where s.network_id = networks.id
      and public.is_store_member(s.id)
  )
);

drop policy if exists card_products_read_store_member on public.card_products;
create policy card_products_read_store_member
on public.card_products for select to authenticated
using (
  exists (
    select 1 from public.stores s
    where s.network_id = card_products.network_id
      and public.is_store_member(s.id)
  )
);

commit;

-- ===== 020_idempotent_payment_receipts.sql =====
-- LIVE NET migration 020: idempotent store payment receipt submission.
begin;

create or replace function public.submit_payment_receipt_idempotent(
  p_store_id uuid,
  p_receipt_number text,
  p_amount_minor bigint,
  p_payment_method text,
  p_transfer_reference text default null,
  p_note text default ''
)
returns public.payment_receipts
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network_id uuid;
  v_currency text;
  v_user_id uuid := (select auth.uid());
  v_result public.payment_receipts;
  v_reference text := nullif(trim(coalesce(p_transfer_reference,'')),'');
  v_note text := trim(coalesce(p_note,''));
begin
  if v_user_id is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_store_member(p_store_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_amount_minor is null or p_amount_minor <= 0 then raise exception 'INVALID_AMOUNT'; end if;
  if length(trim(coalesce(p_receipt_number,''))) < 2 then raise exception 'RECEIPT_NUMBER_REQUIRED'; end if;
  if p_payment_method is null or p_payment_method not in ('CASH','BANK_TRANSFER') then raise exception 'INVALID_PAYMENT_METHOD'; end if;
  if p_payment_method = 'BANK_TRANSFER' and length(coalesce(v_reference,'')) = 0 then
    raise exception 'TRANSFER_REFERENCE_REQUIRED';
  end if;

  select s.network_id,n.currency_code into v_network_id,v_currency
  from public.stores s join public.networks n on n.id = s.network_id
  where s.id = p_store_id and s.is_active and s.archived_at is null and n.is_active;
  if v_network_id is null then raise exception 'STORE_NOT_AVAILABLE'; end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_network_id::text || ':' || trim(p_receipt_number), 0)
  );

  insert into public.payment_receipts(
    network_id,store_id,receipt_number,amount_minor,currency_code,payment_method,
    transfer_reference,note,submitted_by
  ) values (
    v_network_id,p_store_id,trim(p_receipt_number),p_amount_minor,v_currency,
    p_payment_method,v_reference,v_note,v_user_id
  )
  on conflict (network_id,receipt_number) do nothing
  returning * into v_result;

  if not found then
    select * into v_result
    from public.payment_receipts
    where network_id = v_network_id and receipt_number = trim(p_receipt_number)
    for update;

    if not found then raise exception 'RECEIPT_RETRY_LOOKUP_FAILED'; end if;
    if v_result.store_id <> p_store_id
       or v_result.submitted_by <> v_user_id
       or v_result.amount_minor <> p_amount_minor
       or v_result.payment_method <> p_payment_method
       or coalesce(v_result.transfer_reference,'') <> coalesce(v_reference,'')
       or v_result.note <> v_note then
      raise exception 'RECEIPT_NUMBER_CONFLICT';
    end if;
    return v_result;
  end if;

  return v_result;
end;
$$;

revoke execute on function public.submit_payment_receipt_idempotent(uuid,text,bigint,text,text,text) from public, anon;
grant execute on function public.submit_payment_receipt_idempotent(uuid,text,bigint,text,text,text) to authenticated;

commit;

-- ===== 021_idempotent_card_movements.sql =====
-- LIVE NET migration 021: idempotent card delivery and store sale posting.
begin;

alter table public.card_inventory_movements
  add column if not exists client_delivery_id uuid;
alter table public.card_sales
  add column if not exists client_sale_id uuid;

create unique index if not exists card_delivery_client_id_uidx
on public.card_inventory_movements(network_id,client_delivery_id)
where movement_type = 'DELIVERY' and client_delivery_id is not null;

create unique index if not exists card_sale_client_id_uidx
on public.card_sales(store_id,client_sale_id)
where client_sale_id is not null;

create or replace function public.deliver_cards_to_store_idempotent(
  p_batch_id uuid,
  p_store_id uuid,
  p_quantity integer,
  p_note text,
  p_client_delivery_id uuid
)
returns public.card_inventory_movements
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network_id uuid;
  v_batch public.card_batches;
  v_existing public.card_inventory_movements;
  v_result public.card_inventory_movements;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'INVALID_QUANTITY'; end if;
  if p_client_delivery_id is null then raise exception 'CLIENT_DELIVERY_ID_REQUIRED'; end if;

  select network_id into v_network_id from public.card_batches where id = p_batch_id;
  if not found then raise exception 'BATCH_NOT_FOUND'; end if;
  if not public.is_network_admin(v_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if not exists (select 1 from public.networks where id = v_network_id and is_active) then
    raise exception 'NETWORK_NOT_ACTIVE';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_network_id::text || ':' || p_client_delivery_id::text, 0)
  );

  select * into v_existing
  from public.card_inventory_movements
  where network_id = v_network_id
    and movement_type = 'DELIVERY'
    and client_delivery_id = p_client_delivery_id;
  if found then
    if v_existing.created_by <> (select auth.uid())
       or v_existing.batch_id <> p_batch_id
       or v_existing.store_id <> p_store_id
       or v_existing.quantity_delta <> p_quantity
       or v_existing.note <> trim(coalesce(p_note,'')) then
      raise exception 'CLIENT_DELIVERY_ID_CONFLICT';
    end if;
    return v_existing;
  end if;

  select * into v_batch from public.card_batches where id = p_batch_id for update;
  if not found then raise exception 'BATCH_NOT_FOUND'; end if;
  if v_batch.quantity_remaining < p_quantity then raise exception 'INSUFFICIENT_BATCH_STOCK'; end if;

  if not exists (
    select 1 from public.stores s
    where s.id = p_store_id and s.network_id = v_network_id
      and s.is_active and s.archived_at is null
  ) then raise exception 'STORE_NOT_AVAILABLE'; end if;

  update public.card_batches
  set quantity_remaining = quantity_remaining - p_quantity
  where id = p_batch_id;

  insert into public.store_card_inventory(network_id,store_id,product_id,quantity_available,updated_at)
  values (v_network_id,p_store_id,v_batch.product_id,p_quantity,now())
  on conflict (store_id,product_id)
  do update set quantity_available = public.store_card_inventory.quantity_available + excluded.quantity_available,
                updated_at = now();

  insert into public.card_inventory_movements(
    network_id,store_id,product_id,batch_id,movement_type,quantity_delta,note,created_by,client_delivery_id
  ) values (
    v_network_id,p_store_id,v_batch.product_id,p_batch_id,'DELIVERY',p_quantity,
    trim(coalesce(p_note,'')),(select auth.uid()),p_client_delivery_id
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_network_id,(select auth.uid()),'CARDS_DELIVERED','card_inventory',v_result.id,
          jsonb_build_object('store_id',p_store_id,'product_id',v_batch.product_id,
            'quantity',p_quantity,'client_delivery_id',p_client_delivery_id));
  return v_result;
end;
$$;

create or replace function public.record_store_card_sale_idempotent(
  p_store_id uuid,
  p_product_id uuid,
  p_quantity integer,
  p_unit_price_minor bigint,
  p_client_sale_id uuid
)
returns public.card_sales
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network_id uuid;
  v_balance integer;
  v_existing public.card_sales;
  v_result public.card_sales;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'INVALID_QUANTITY'; end if;
  if p_unit_price_minor is null or p_unit_price_minor < 0 then raise exception 'INVALID_PRICE'; end if;
  if p_client_sale_id is null then raise exception 'CLIENT_SALE_ID_REQUIRED'; end if;
  if not public.is_store_member(p_store_id) then raise exception 'NOT_AUTHORIZED'; end if;

  select s.network_id into v_network_id
  from public.stores s
  join public.networks n on n.id = s.network_id and n.is_active
  where s.id = p_store_id and s.is_active and s.archived_at is null;
  if v_network_id is null then raise exception 'STORE_NOT_AVAILABLE'; end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_store_id::text || ':' || p_client_sale_id::text, 0)
  );

  select * into v_existing
  from public.card_sales
  where store_id = p_store_id and client_sale_id = p_client_sale_id;
  if found then
    if v_existing.created_by <> (select auth.uid())
       or v_existing.product_id <> p_product_id
       or v_existing.quantity <> p_quantity
       or v_existing.unit_price_minor <> p_unit_price_minor then
      raise exception 'CLIENT_SALE_ID_CONFLICT';
    end if;
    return v_existing;
  end if;

  if not exists (
    select 1 from public.card_products p
    where p.id = p_product_id and p.network_id = v_network_id and p.is_active
  ) then raise exception 'PRODUCT_NOT_AVAILABLE'; end if;

  select i.quantity_available into v_balance
  from public.store_card_inventory i
  where i.store_id = p_store_id and i.product_id = p_product_id
  for update;
  if not found or v_balance < p_quantity then raise exception 'INSUFFICIENT_STORE_STOCK'; end if;

  update public.store_card_inventory
  set quantity_available = quantity_available - p_quantity, updated_at = now()
  where store_id = p_store_id and product_id = p_product_id;

  insert into public.card_sales(
    network_id,store_id,product_id,quantity,unit_price_minor,created_by,client_sale_id
  ) values (
    v_network_id,p_store_id,p_product_id,p_quantity,p_unit_price_minor,(select auth.uid()),p_client_sale_id
  ) returning * into v_result;

  insert into public.card_inventory_movements(
    network_id,store_id,product_id,movement_type,quantity_delta,reference_id,note,created_by
  ) values (
    v_network_id,p_store_id,p_product_id,'SALE',-p_quantity,v_result.id,
    'Store card sale',(select auth.uid())
  );

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_network_id,(select auth.uid()),'STORE_CARD_SALE_RECORDED','card_sale',v_result.id,
          jsonb_build_object('store_id',p_store_id,'product_id',p_product_id,
            'quantity',p_quantity,'total_minor',v_result.total_minor,'client_sale_id',p_client_sale_id));

  return v_result;
end;
$$;

revoke execute on function public.deliver_cards_to_store_idempotent(uuid,uuid,integer,text,uuid) from public, anon;
revoke execute on function public.record_store_card_sale_idempotent(uuid,uuid,integer,bigint,uuid) from public, anon;
grant execute on function public.deliver_cards_to_store_idempotent(uuid,uuid,integer,text,uuid) to authenticated;
grant execute on function public.record_store_card_sale_idempotent(uuid,uuid,integer,bigint,uuid) to authenticated;

commit;

-- ===== 022_network_user_management.sql =====
-- LIVE NET migration 022: controlled network-user onboarding and access changes.
begin;

create or replace function public.approve_network_user(
  p_network_id uuid,
  p_user_id uuid,
  p_member_role text
)
returns public.network_members
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result public.network_members;
  v_profile public.user_profiles;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_member_role is null or p_member_role not in ('operator','viewer') then raise exception 'INVALID_MEMBER_ROLE'; end if;

  select * into v_profile
  from public.user_profiles
  where user_id = p_user_id
  for update;
  if not found then raise exception 'USER_PROFILE_NOT_FOUND'; end if;
  if not v_profile.is_active or v_profile.role <> 'pending' then
    raise exception 'USER_NOT_PENDING';
  end if;
  if exists (select 1 from public.network_members where user_id = p_user_id) then
    raise exception 'USER_ALREADY_HAS_NETWORK_MEMBERSHIP';
  end if;

  insert into public.network_members(network_id,user_id,member_role)
  values (p_network_id,p_user_id,p_member_role)
  returning * into v_result;

  update public.user_profiles
  set role = p_member_role, is_active = true, updated_at = now()
  where user_id = p_user_id;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'NETWORK_USER_APPROVED','user_profile',p_user_id,
          jsonb_build_object('member_role',p_member_role));
  return v_result;
end;
$$;

create or replace function public.update_network_user_role(
  p_network_id uuid,
  p_user_id uuid,
  p_member_role text
)
returns public.network_members
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result public.network_members;
  v_old_role text;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_user_id = (select auth.uid()) then raise exception 'CANNOT_CHANGE_OWN_ROLE'; end if;
  if p_member_role is null or p_member_role not in ('operator','viewer') then raise exception 'INVALID_MEMBER_ROLE'; end if;

  select member_role into v_old_role
  from public.network_members
  where network_id = p_network_id and user_id = p_user_id
  for update;
  if not found then raise exception 'NETWORK_USER_NOT_FOUND'; end if;
  if v_old_role = 'admin' then raise exception 'ADMIN_ROLE_CHANGE_NOT_ALLOWED'; end if;

  update public.network_members
  set member_role = p_member_role
  where network_id = p_network_id and user_id = p_user_id
  returning * into v_result;

  update public.user_profiles
  set role = p_member_role, updated_at = now()
  where user_id = p_user_id;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'NETWORK_USER_ROLE_CHANGED','user_profile',p_user_id,
          jsonb_build_object('old_role',v_old_role,'new_role',p_member_role));
  return v_result;
end;
$$;

create or replace function public.deactivate_network_user(
  p_network_id uuid,
  p_user_id uuid,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_user_id = (select auth.uid()) then raise exception 'CANNOT_DEACTIVATE_SELF'; end if;
  if length(trim(coalesce(p_reason,''))) < 3 then raise exception 'DEACTIVATION_REASON_REQUIRED'; end if;

  select member_role into v_role
  from public.network_members
  where network_id = p_network_id and user_id = p_user_id
  for update;
  if not found then raise exception 'NETWORK_USER_NOT_FOUND'; end if;
  if v_role = 'admin' then raise exception 'ADMIN_DEACTIVATION_NOT_ALLOWED'; end if;

  update public.user_profiles
  set is_active = false, updated_at = now()
  where user_id = p_user_id;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'NETWORK_USER_DEACTIVATED','user_profile',p_user_id,
          jsonb_build_object('reason',trim(p_reason)));
  return true;
end;
$$;

revoke execute on function public.approve_network_user(uuid,uuid,text) from public, anon;
revoke execute on function public.update_network_user_role(uuid,uuid,text) from public, anon;
revoke execute on function public.deactivate_network_user(uuid,uuid,text) from public, anon;
grant execute on function public.approve_network_user(uuid,uuid,text) to authenticated;
grant execute on function public.update_network_user_role(uuid,uuid,text) to authenticated;
grant execute on function public.deactivate_network_user(uuid,uuid,text) to authenticated;

commit;

-- ===== 023_operator_daily_access.sql =====
-- LIVE NET migration 023: scoped operator access to daily store/order operations.
begin;

create or replace function public.is_network_operator(p_network_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.network_members nm
    join public.user_profiles up on up.user_id = nm.user_id
    where nm.network_id = p_network_id
      and nm.user_id = (select auth.uid())
      and nm.member_role in ('admin','operator')
      and up.is_active
  );
$$;

revoke execute on function public.is_network_operator(uuid) from public, anon;
grant execute on function public.is_network_operator(uuid) to authenticated;

drop policy if exists stores_read_authorized on public.stores;
create policy stores_read_authorized on public.stores for select to authenticated
using (public.is_network_member(network_id) or public.is_store_member(id));

drop policy if exists orders_read_authorized on public.orders;
create policy orders_read_authorized on public.orders for select to authenticated
using (public.is_network_member(network_id) or public.is_store_member(store_id));

drop policy if exists card_batches_admin_read on public.card_batches;
create policy card_batches_admin_read on public.card_batches for select to authenticated
using (public.is_network_operator(network_id));

drop policy if exists card_sales_read_authorized on public.card_sales;
create policy card_sales_read_authorized on public.card_sales for select to authenticated
using (public.is_network_operator(network_id) or public.is_store_member(store_id));

drop policy if exists store_inventory_read_authorized on public.store_card_inventory;
create policy store_inventory_read_authorized on public.store_card_inventory for select to authenticated
using (public.is_network_operator(network_id) or public.is_store_member(store_id));

drop policy if exists inventory_movements_read_authorized on public.card_inventory_movements;
create policy inventory_movements_read_authorized on public.card_inventory_movements for select to authenticated
using (public.is_network_operator(network_id) or public.is_store_member(store_id));

create or replace function public.review_store_order(
  p_order_id uuid, p_approve boolean, p_rejection_reason text default null
)
returns public.orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders;
begin
  select * into v_order from public.orders where id = p_order_id for update;
  if not found then raise exception 'ORDER_NOT_FOUND'; end if;
  if not public.is_network_operator(v_order.network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_approve is null then raise exception 'APPROVAL_DECISION_REQUIRED'; end if;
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

revoke execute on function public.review_store_order(uuid,boolean,text) from public, anon;
grant execute on function public.review_store_order(uuid,boolean,text) to authenticated;

commit;

-- ===== 024_idempotent_financial_transfers.sql =====
-- LIVE NET migration 024: idempotent internal financial transfers.
begin;

create table if not exists public.financial_transfer_requests (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  client_transfer_id uuid not null,
  source_account_id uuid not null references public.financial_accounts(id) on delete restrict,
  destination_account_id uuid not null references public.financial_accounts(id) on delete restrict,
  amount_minor bigint not null check (amount_minor > 0),
  description text not null,
  out_entry_id uuid not null references public.financial_entries(id) on delete restrict,
  in_entry_id uuid not null references public.financial_entries(id) on delete restrict,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (network_id,client_transfer_id)
);

alter table public.financial_transfer_requests enable row level security;
drop policy if exists financial_transfer_requests_admin_read on public.financial_transfer_requests;
create policy financial_transfer_requests_admin_read
on public.financial_transfer_requests for select to authenticated
using (public.is_network_admin(network_id));
grant select on public.financial_transfer_requests to authenticated;

create or replace function public.post_financial_transfer_idempotent(
  p_source_account_id uuid,
  p_destination_account_id uuid,
  p_amount_minor bigint,
  p_description text,
  p_client_transfer_id uuid
)
returns table(out_entry_id uuid,in_entry_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network_id uuid;
  v_existing public.financial_transfer_requests;
  v_out_id uuid;
  v_in_id uuid;
  v_description text := trim(coalesce(p_description,''));
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_client_transfer_id is null then raise exception 'CLIENT_TRANSFER_ID_REQUIRED'; end if;
  if p_amount_minor is null or p_amount_minor <= 0 then raise exception 'INVALID_AMOUNT'; end if;
  if p_source_account_id = p_destination_account_id then raise exception 'SAME_ACCOUNT_TRANSFER'; end if;

  select network_id into v_network_id
  from public.financial_accounts where id = p_source_account_id;
  if not found then raise exception 'SOURCE_ACCOUNT_NOT_FOUND'; end if;
  if not public.is_network_admin(v_network_id) then raise exception 'NOT_AUTHORIZED'; end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_network_id::text || ':' || p_client_transfer_id::text, 0)
  );

  select * into v_existing
  from public.financial_transfer_requests
  where network_id = v_network_id and client_transfer_id = p_client_transfer_id;
  if found then
    if v_existing.created_by <> (select auth.uid())
       or v_existing.source_account_id <> p_source_account_id
       or v_existing.destination_account_id <> p_destination_account_id
       or v_existing.amount_minor <> p_amount_minor
       or v_existing.description <> v_description then
      raise exception 'CLIENT_TRANSFER_ID_CONFLICT';
    end if;
    return query select v_existing.out_entry_id,v_existing.in_entry_id;
    return;
  end if;

  select t.out_entry_id,t.in_entry_id into v_out_id,v_in_id
  from public.post_financial_transfer(
    p_source_account_id,p_destination_account_id,p_amount_minor,v_description
  ) t;

  insert into public.financial_transfer_requests(
    network_id,client_transfer_id,source_account_id,destination_account_id,
    amount_minor,description,out_entry_id,in_entry_id,created_by
  ) values (
    v_network_id,p_client_transfer_id,p_source_account_id,p_destination_account_id,
    p_amount_minor,v_description,v_out_id,v_in_id,(select auth.uid())
  );

  return query select v_out_id,v_in_id;
end;
$$;

revoke execute on function public.post_financial_transfer_idempotent(uuid,uuid,bigint,text,uuid) from public, anon;
grant execute on function public.post_financial_transfer_idempotent(uuid,uuid,bigint,text,uuid) to authenticated;

commit;

-- ===== 025_financial_dashboard_summary.sql =====
-- LIVE NET migration 025: secure aggregated financial dashboard summary.
begin;

create or replace function public.get_financial_summary(
  p_network_id uuid,
  p_period_start date,
  p_period_end date
)
returns table(
  currency_code text,
  total_balance_minor bigint,
  income_minor bigint,
  expense_minor bigint,
  net_profit_minor bigint,
  maintenance_fund_balance_minor bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_timezone text;
  v_currency text;
  v_income numeric := 0;
  v_expense numeric := 0;
  v_balance numeric := 0;
  v_maintenance numeric := 0;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_period_start is null or p_period_end is null or p_period_end < p_period_start then
    raise exception 'INVALID_SUMMARY_PERIOD';
  end if;

  select n.timezone,n.currency_code into v_timezone,v_currency
  from public.networks n where n.id = p_network_id and n.is_active;
  if not found then raise exception 'NETWORK_NOT_ACTIVE'; end if;

  select
    coalesce(sum(case
      when e.entry_type = 'INCOME' then e.amount_minor
      when e.entry_type = 'REVERSAL' and e.reversal_of_type = 'EXPENSE' then e.amount_minor
      else 0 end),0),
    coalesce(sum(case
      when e.entry_type = 'EXPENSE' then e.amount_minor
      when e.entry_type = 'REVERSAL' and e.reversal_of_type = 'INCOME' then e.amount_minor
      else 0 end),0)
  into v_income,v_expense
  from public.financial_entries e
  join public.financial_accounts a on a.id = e.account_id
  where e.network_id = p_network_id
    and a.account_type in ('cashbox','bank','network_fund')
    and e.created_at >= (p_period_start::timestamp at time zone v_timezone)
    and e.created_at < ((p_period_end + 1)::timestamp at time zone v_timezone);

  select coalesce(sum(b.balance_minor),0)
  into v_balance
  from public.financial_account_balances b
  where b.network_id = p_network_id
    and b.account_type in ('cashbox','bank','network_fund')
    and b.account_key <> 'MAINTENANCE_FUND';

  select coalesce(b.balance_minor,0)
  into v_maintenance
  from public.financial_account_balances b
  where b.network_id = p_network_id and b.account_key = 'MAINTENANCE_FUND';

  return query select v_currency,v_balance::bigint,v_income::bigint,v_expense::bigint,
    (v_income-v_expense)::bigint,v_maintenance::bigint;
end;
$$;

revoke execute on function public.get_financial_summary(uuid,date,date) from public, anon;
grant execute on function public.get_financial_summary(uuid,date,date) to authenticated;

commit;
