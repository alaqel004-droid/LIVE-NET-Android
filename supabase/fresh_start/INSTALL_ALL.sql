-- ============================================================
-- supabase/fresh_start/001_core_foundation.sql
-- ============================================================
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

-- ============================================================
-- supabase/fresh_start/002_inventory_ledger.sql
-- ============================================================
-- LIVE NET fresh database: inventory ledger
-- Depends only on supabase/fresh_start/001_core_foundation.sql.
begin;

create table if not exists public.inventory_items (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  sku text,
  name text not null check (length(trim(name)) between 1 and 160),
  unit text not null default 'piece' check (length(trim(unit)) between 1 and 24),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (network_id, id)
);
create unique index if not exists inventory_items_network_sku_uq
  on public.inventory_items(network_id, lower(sku)) where sku is not null;

create unique index if not exists stores_id_network_uq on public.stores(id, network_id);

create table if not exists public.stock_movements (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  store_id uuid not null,
  item_id uuid not null,
  movement_type text not null check (movement_type in ('opening','receipt','issue','adjustment_in','adjustment_out')),
  quantity numeric(14,3) not null check (quantity > 0),
  occurred_at timestamptz not null default now(),
  reference text,
  notes text,
  idempotency_key text not null check (length(trim(idempotency_key)) between 8 and 160),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  foreign key (store_id, network_id) references public.stores(id, network_id),
  foreign key (item_id, network_id) references public.inventory_items(id, network_id),
  unique (network_id, idempotency_key)
);
create index if not exists stock_movements_store_item_time_idx
  on public.stock_movements(store_id, item_id, occurred_at, created_at);

create or replace view public.stock_balances with (security_invoker = true) as
select
  m.network_id, m.store_id, m.item_id,
  coalesce(sum(case when m.movement_type in ('opening','receipt','adjustment_in') then m.quantity
                    when m.movement_type in ('issue','adjustment_out') then -m.quantity end), 0)::numeric(14,3) as quantity_on_hand
from public.stock_movements m
group by m.network_id, m.store_id, m.item_id;

create or replace function public.live_net_post_stock_movement(
  p_store_id uuid, p_item_id uuid, p_movement_type text, p_quantity numeric,
  p_idempotency_key text, p_reference text default null, p_notes text default null,
  p_occurred_at timestamptz default now()
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_network_id uuid;
  v_movement_id uuid;
  v_current numeric(14,3);
  v_delta numeric(14,3);
  v_role text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'Quantity must be greater than zero'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid idempotency key'; end if;
  if p_movement_type not in ('opening','receipt','issue','adjustment_in','adjustment_out') then
    raise exception 'Unsupported stock movement type';
  end if;
  select s.network_id into v_network_id from public.stores s
    where s.id = p_store_id and s.status = 'active';
  if v_network_id is null then raise exception 'Store not found or inactive'; end if;
  if not exists (select 1 from public.inventory_items i
      where i.id = p_item_id and i.network_id = v_network_id and i.is_active) then
    raise exception 'Inventory item not found or inactive';
  end if;
  select m.role into v_role from public.network_memberships m
    where m.network_id = v_network_id and m.user_id = auth.uid() and m.status = 'active';
  if v_role is null then raise exception 'Active network membership required'; end if;
  if v_role not in ('owner','admin','operator') then raise exception 'Role cannot post stock movements'; end if;
  if v_role = 'operator' and not exists (
    select 1 from public.store_memberships sm where sm.store_id = p_store_id
      and sm.user_id = auth.uid() and sm.status = 'active' and sm.role in ('manager','operator')
  ) then raise exception 'Operator is not assigned to this store'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_store_id::text || ':' || p_item_id::text, 0));
  select id into v_movement_id from public.stock_movements
    where network_id = v_network_id and idempotency_key = p_idempotency_key;
  if v_movement_id is not null then
    if not exists (select 1 from public.stock_movements where id = v_movement_id
      and store_id = p_store_id and item_id = p_item_id and movement_type = p_movement_type
      and quantity = p_quantity and reference is not distinct from p_reference
      and notes is not distinct from p_notes) then
      raise exception 'Stock movement idempotency key was reused with different details';
    end if;
    return v_movement_id;
  end if;
  select coalesce(sum(case when movement_type in ('opening','receipt','adjustment_in') then quantity
                           else -quantity end), 0)
    into v_current from public.stock_movements
    where store_id = p_store_id and item_id = p_item_id;
  v_delta := case when p_movement_type in ('opening','receipt','adjustment_in')
                  then p_quantity else -p_quantity end;
  if v_current + v_delta < 0 then raise exception 'Insufficient stock'; end if;
  if p_movement_type = 'opening' and exists (select 1 from public.stock_movements
      where store_id = p_store_id and item_id = p_item_id and movement_type = 'opening') then
    raise exception 'Opening balance already recorded for this store and item';
  end if;
  insert into public.stock_movements(network_id, store_id, item_id, movement_type, quantity,
    idempotency_key, reference, notes, occurred_at, created_by)
  values (v_network_id, p_store_id, p_item_id, p_movement_type, p_quantity,
    p_idempotency_key, p_reference, p_notes, coalesce(p_occurred_at, now()), auth.uid())
  returning id into v_movement_id;
  return v_movement_id;
end; $$;

drop trigger if exists inventory_items_touch_updated_at on public.inventory_items;
create trigger inventory_items_touch_updated_at before update on public.inventory_items
for each row execute function public.live_net_touch_updated_at();

alter table public.inventory_items enable row level security;
alter table public.stock_movements enable row level security;

create policy inventory_items_read_member on public.inventory_items
  for select to authenticated using (public.live_net_can_access_operations(network_id));
create policy stock_movements_read_member on public.stock_movements
  for select to authenticated using (public.live_net_can_access_operations(network_id));

revoke all on function public.live_net_post_stock_movement(uuid,uuid,text,numeric,text,text,text,timestamptz) from public, anon;
grant execute on function public.live_net_post_stock_movement(uuid,uuid,text,numeric,text,text,text,timestamptz) to authenticated;
grant select on public.inventory_items, public.stock_movements, public.stock_balances to authenticated;

commit;

-- ============================================================
-- supabase/fresh_start/003_financial_ledger.sql
-- ============================================================
-- LIVE NET fresh database: immutable double-entry financial ledger
-- Depends only on 001_core_foundation.sql.
begin;

create table if not exists public.financial_transactions (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  transaction_type text not null check (transaction_type in ('income','expense','transfer','contribution','withdrawal','maintenance_allocation','opening_balance','adjustment')),
  description text not null check (length(trim(description)) between 1 and 500),
  reference text,
  idempotency_key text not null check (length(trim(idempotency_key)) between 8 and 160),
  occurred_at timestamptz not null default now(),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  unique (network_id, idempotency_key),
  unique (id, network_id)
);

create table if not exists public.financial_postings (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  transaction_id uuid not null,
  account_id uuid not null references public.financial_accounts(id),
  debit_amount numeric(18,2) not null default 0 check (debit_amount >= 0),
  credit_amount numeric(18,2) not null default 0 check (credit_amount >= 0),
  created_at timestamptz not null default now(),
  foreign key (transaction_id, network_id) references public.financial_transactions(id, network_id) on delete cascade,
  check ((debit_amount > 0 and credit_amount = 0) or (credit_amount > 0 and debit_amount = 0))
);
create index if not exists financial_transactions_network_time_idx
  on public.financial_transactions(network_id, occurred_at desc);
create index if not exists financial_postings_account_idx
  on public.financial_postings(account_id, created_at);

create or replace function public.live_net_create_financial_account(
  p_network_id uuid, p_account_type text, p_name text, p_owner_user_id uuid default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then
    raise exception 'Network administrator permission required';
  end if;
  if p_account_type not in ('network','maintenance','personal','operational') then
    raise exception 'Unsupported financial account type';
  end if;
  if p_account_type = 'personal' and p_owner_user_id is null then
    raise exception 'Personal account owner is required';
  elsif p_account_type <> 'personal' and p_owner_user_id is not null then
    raise exception 'Only personal accounts may have a personal owner';
  end if;
  if p_owner_user_id is not null and not exists (select 1 from public.network_memberships
      where network_id = p_network_id and user_id = p_owner_user_id and status = 'active') then
    raise exception 'Personal account owner must be an active network member';
  end if;
  insert into public.financial_accounts(network_id, account_type, name, owner_user_id)
  values (p_network_id, p_account_type, trim(p_name), p_owner_user_id) returning id into v_id;
  return v_id;
end; $$;

create or replace function public.live_net_post_financial_transaction(
  p_network_id uuid, p_transaction_type text, p_description text,
  p_idempotency_key text, p_lines jsonb, p_reference text default null,
  p_occurred_at timestamptz default now()
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_transaction_id uuid;
  v_debits numeric(18,2);
  v_credits numeric(18,2);
  v_count integer;
begin
  if auth.uid() is null or not public.live_net_is_member(p_network_id) then
    raise exception 'Active network membership required';
  end if;
  if not public.live_net_is_admin(p_network_id) and not exists (
    select 1 from public.network_memberships where network_id = p_network_id
      and user_id = auth.uid() and status = 'active' and role = 'operator'
  ) then raise exception 'Not authorized to post financial transactions'; end if;
  if p_transaction_type not in ('income','expense','transfer','contribution','withdrawal','maintenance_allocation','opening_balance','adjustment') then
    raise exception 'Unsupported transaction type';
  end if;
  if jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) < 2 then
    raise exception 'At least two financial postings are required';
  end if;
  if exists (select 1 from jsonb_array_elements(p_lines) x
      where (x->>'account_id') is null or (x->>'debit') is null or (x->>'credit') is null
         or (x->>'debit') !~ '^[0-9]+(\.[0-9]{1,2})?$'
         or (x->>'credit') !~ '^[0-9]+(\.[0-9]{1,2})?$') then
    raise exception 'Invalid financial posting line';
  end if;
  if exists (select 1 from jsonb_array_elements(p_lines) x
      where ((x->>'debit')::numeric > 0 and (x->>'credit')::numeric > 0)
         or ((x->>'debit')::numeric = 0 and (x->>'credit')::numeric = 0)) then
    raise exception 'Each posting must contain either a debit or a credit';
  end if;
  select count(*), coalesce(sum((x->>'debit')::numeric),0), coalesce(sum((x->>'credit')::numeric),0)
    into v_count, v_debits, v_credits from jsonb_array_elements(p_lines) x;
  if v_debits <= 0 or v_debits <> v_credits then
    raise exception 'Financial transaction is not balanced';
  end if;
  if exists (select 1 from jsonb_array_elements(p_lines) x
      left join public.financial_accounts a on a.id = (x->>'account_id')::uuid
      where a.id is null or a.network_id <> p_network_id or not a.is_active) then
    raise exception 'One or more financial accounts are invalid or inactive';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_network_id::text || ':' || p_idempotency_key, 0));
  select id into v_transaction_id from public.financial_transactions
    where network_id = p_network_id and idempotency_key = p_idempotency_key;
  if v_transaction_id is not null then
    if not exists (select 1 from public.financial_transactions t where t.id = v_transaction_id
      and t.transaction_type = p_transaction_type and t.description = trim(p_description)
      and t.reference is not distinct from p_reference) then
      raise exception 'Financial idempotency key was reused with different transaction details';
    end if;
    if (select count(*) from public.financial_postings where transaction_id = v_transaction_id) <> jsonb_array_length(p_lines)
       or exists (
         select account_id, debit_amount, credit_amount from public.financial_postings where transaction_id = v_transaction_id
         except
         select (x->>'account_id')::uuid, (x->>'debit')::numeric(18,2), (x->>'credit')::numeric(18,2)
           from jsonb_array_elements(p_lines) x
       ) or exists (
         select (x->>'account_id')::uuid, (x->>'debit')::numeric(18,2), (x->>'credit')::numeric(18,2)
           from jsonb_array_elements(p_lines) x
         except
         select account_id, debit_amount, credit_amount from public.financial_postings where transaction_id = v_transaction_id
       ) then
      raise exception 'Financial idempotency key was reused with different posting lines';
    end if;
    return v_transaction_id;
  end if;
  insert into public.financial_transactions(network_id, transaction_type, description, reference,
    idempotency_key, occurred_at, created_by)
  values (p_network_id, p_transaction_type, trim(p_description), p_reference,
    p_idempotency_key, coalesce(p_occurred_at, now()), auth.uid())
  returning id into v_transaction_id;
  insert into public.financial_postings(network_id, transaction_id, account_id, debit_amount, credit_amount)
  select p_network_id, v_transaction_id, (x->>'account_id')::uuid,
    (x->>'debit')::numeric(18,2), (x->>'credit')::numeric(18,2)
  from jsonb_array_elements(p_lines) x;
  return v_transaction_id;
end; $$;

create or replace view public.financial_account_balances with (security_invoker = true) as
select a.network_id, a.id as account_id, a.account_type, a.name, a.owner_user_id,
  coalesce(sum(case when a.account_type = 'income' then p.credit_amount - p.debit_amount
    else p.debit_amount - p.credit_amount end), 0)::numeric(18,2) as balance
from public.financial_accounts a
left join public.financial_postings p on p.account_id = a.id and p.network_id = a.network_id
group by a.network_id, a.id, a.account_type, a.name, a.owner_user_id;

alter table public.financial_transactions enable row level security;
alter table public.financial_postings enable row level security;
create policy financial_transactions_read_member on public.financial_transactions
  for select to authenticated using (public.live_net_can_access_operations(network_id));
create policy financial_postings_read_member on public.financial_postings
  for select to authenticated using (public.live_net_can_access_operations(network_id));

revoke all on function public.live_net_create_financial_account(uuid,text,text,uuid) from public, anon;
revoke all on function public.live_net_post_financial_transaction(uuid,text,text,text,jsonb,text,timestamptz) from public, anon;
grant execute on function public.live_net_create_financial_account(uuid,text,text,uuid) to authenticated;
grant execute on function public.live_net_post_financial_transaction(uuid,text,text,text,jsonb,text,timestamptz) to authenticated;
grant select on public.financial_transactions, public.financial_postings, public.financial_account_balances to authenticated;

commit;

-- ============================================================
-- supabase/fresh_start/004_cards_and_sales.sql
-- ============================================================
-- LIVE NET fresh database: cards, batches, sales and receipts
-- Depends only on 001_core_foundation.sql and 003_financial_ledger.sql.
begin;

create table if not exists public.card_products (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 160),
  denomination numeric(18,2) not null check (denomination > 0),
  validity_days integer check (validity_days is null or validity_days > 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (id, network_id)
);

create table if not exists public.card_batches (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  product_id uuid not null,
  batch_code text not null,
  received_quantity integer not null check (received_quantity > 0),
  unit_cost numeric(18,2) not null default 0 check (unit_cost >= 0),
  received_at timestamptz not null default now(),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  foreign key (product_id, network_id) references public.card_products(id, network_id),
  unique (network_id, batch_code),
  unique (id, network_id)
);

create table if not exists public.card_inventory_movements (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  batch_id uuid not null,
  movement_type text not null check (movement_type in ('receipt','sale','adjustment_in','adjustment_out','return')),
  quantity integer not null check (quantity > 0),
  reference_type text,
  reference_id uuid,
  idempotency_key text not null,
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  foreign key (batch_id, network_id) references public.card_batches(id, network_id),
  unique (network_id, idempotency_key)
);
create index if not exists card_inventory_batch_idx on public.card_inventory_movements(batch_id, created_at);

create or replace view public.card_batch_balances with (security_invoker = true) as
select b.network_id, b.id as batch_id, b.product_id, b.batch_code, b.received_at,
  coalesce(sum(case when m.movement_type in ('receipt','adjustment_in','return') then m.quantity
                    when m.movement_type in ('sale','adjustment_out') then -m.quantity end),0)::bigint as quantity_on_hand
from public.card_batches b left join public.card_inventory_movements m on m.batch_id = b.id
group by b.network_id, b.id, b.product_id, b.batch_code, b.received_at;

create table if not exists public.card_sales (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  store_id uuid not null,
  product_id uuid not null,
  quantity integer not null check (quantity > 0),
  unit_price numeric(18,2) not null check (unit_price >= 0),
  total_amount numeric(18,2) generated always as (quantity * unit_price) stored,
  customer_reference text,
  status text not null default 'completed' check (status in ('completed','reversed')),
  idempotency_key text not null,
  sold_at timestamptz not null default now(),
  sold_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  foreign key (store_id, network_id) references public.stores(id, network_id),
  foreign key (product_id, network_id) references public.card_products(id, network_id),
  unique (network_id, idempotency_key),
  unique (id, network_id)
);

create table if not exists public.payment_receipts (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  sale_id uuid not null,
  account_id uuid not null references public.financial_accounts(id),
  amount numeric(18,2) not null check (amount > 0),
  payment_method text not null check (payment_method in ('cash','bank_transfer','electronic','other')),
  reference text,
  idempotency_key text not null,
  received_at timestamptz not null default now(),
  received_by uuid not null references public.profiles(id),
  foreign key (sale_id, network_id) references public.card_sales(id, network_id),
  unique (network_id, idempotency_key)
);

alter table public.payment_receipts
  add column if not exists financial_transaction_id uuid references public.financial_transactions(id);

create or replace function public.live_net_record_card_payment(
  p_network_id uuid, p_sale_id uuid, p_receiving_account_id uuid, p_income_account_id uuid,
  p_amount numeric, p_payment_method text, p_idempotency_key text, p_reference text default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_receipt$
declare
  v_receipt_id uuid;
  v_sale_total numeric(18,2);
  v_store_id uuid;
  v_role text;
  v_paid numeric(18,2);
  v_transaction_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_member(p_network_id) then
    raise exception 'Active network membership required';
  end if;
  select role into v_role from public.network_memberships where network_id = p_network_id and user_id = auth.uid() and status = 'active';
  if v_role is null or v_role not in ('owner','admin','operator') then raise exception 'Role cannot record card payments'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Payment amount must be positive'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid idempotency key'; end if;
  if p_payment_method not in ('cash','bank_transfer','electronic','other') then raise exception 'Invalid payment method'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_network_id::text || ':' || p_idempotency_key,0));
  select total_amount, store_id into v_sale_total, v_store_id from public.card_sales
    where id = p_sale_id and network_id = p_network_id and status = 'completed' for update;
  if not found then raise exception 'Completed sale not found'; end if;
  if v_role = 'operator' and not exists (select 1 from public.store_memberships
    where store_id = v_store_id and user_id = auth.uid() and status = 'active' and role in ('manager','operator')) then
    raise exception 'Operator is not assigned to this sale store';
  end if;
  select id into v_receipt_id from public.payment_receipts
    where network_id = p_network_id and idempotency_key = p_idempotency_key;
  if v_receipt_id is not null then
    if not exists (select 1 from public.payment_receipts where id = v_receipt_id
      and sale_id = p_sale_id and account_id = p_receiving_account_id and amount = p_amount
      and payment_method = p_payment_method and reference is not distinct from p_reference) then
      raise exception 'Payment idempotency key was reused with different details';
    end if;
    return v_receipt_id;
  end if;
  if not exists (select 1 from public.financial_accounts where id = p_receiving_account_id
      and network_id = p_network_id and is_active and account_type in ('network','operational')) then
    raise exception 'Invalid receiving account';
  end if;
  if not exists (select 1 from public.financial_accounts where id = p_income_account_id
      and network_id = p_network_id and is_active and account_type = 'income') then
    raise exception 'Invalid income account';
  end if;
  select coalesce(sum(amount),0) into v_paid from public.payment_receipts
    where sale_id = p_sale_id and network_id = p_network_id;
  if p_amount > v_sale_total - v_paid then raise exception 'Payment exceeds outstanding sale balance'; end if;
  v_transaction_id := public.live_net_post_financial_transaction(
    p_network_id, 'income', 'تحصيل قيمة مبيعات بطاقات',
    'card-payment:' || md5(p_idempotency_key),
    jsonb_build_array(
      jsonb_build_object('account_id',p_receiving_account_id,'debit',p_amount,'credit',0),
      jsonb_build_object('account_id',p_income_account_id,'debit',0,'credit',p_amount)
    ), p_reference, now()
  );
  insert into public.payment_receipts(network_id, sale_id, account_id, amount, payment_method,
    reference, idempotency_key, received_by, financial_transaction_id)
  values (p_network_id, p_sale_id, p_receiving_account_id, p_amount, p_payment_method,
    p_reference, p_idempotency_key, auth.uid(), v_transaction_id)
  returning id into v_receipt_id;
  return v_receipt_id;
end; $ln_receipt$;

create or replace function public.live_net_receive_card_batch(
  p_network_id uuid, p_product_id uuid, p_batch_code text, p_quantity integer,
  p_unit_cost numeric, p_idempotency_key text
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_batch_id uuid;
  v_existing_product uuid;
  v_existing_quantity integer;
  v_existing_cost numeric(18,2);
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_quantity <= 0 or p_unit_cost < 0 then raise exception 'Invalid batch quantity or cost'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid idempotency key'; end if;
  if not exists (select 1 from public.card_products where id = p_product_id and network_id = p_network_id and is_active) then
    raise exception 'Card product not found or inactive';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_network_id::text || ':' || p_idempotency_key,0));
  select id, product_id, received_quantity, unit_cost
    into v_batch_id, v_existing_product, v_existing_quantity, v_existing_cost
    from public.card_batches where network_id = p_network_id and batch_code = trim(p_batch_code);
  if v_batch_id is not null then
    if v_existing_product <> p_product_id or v_existing_quantity <> p_quantity or v_existing_cost <> p_unit_cost
       or not exists (select 1 from public.card_inventory_movements
         where network_id = p_network_id and batch_id = v_batch_id
           and movement_type = 'receipt' and idempotency_key = p_idempotency_key) then
      raise exception 'Batch code already exists with different receipt details';
    end if;
    return v_batch_id;
  end if;
  insert into public.card_batches(network_id, product_id, batch_code, received_quantity, unit_cost, created_by)
    values (p_network_id, p_product_id, trim(p_batch_code), p_quantity, p_unit_cost, auth.uid()) returning id into v_batch_id;
  insert into public.card_inventory_movements(network_id, batch_id, movement_type, quantity, idempotency_key, created_by)
    values (p_network_id, v_batch_id, 'receipt', p_quantity, p_idempotency_key, auth.uid());
  return v_batch_id;
end; $$;

create or replace function public.live_net_sell_cards(
  p_network_id uuid, p_store_id uuid, p_product_id uuid, p_quantity integer,
  p_unit_price numeric, p_idempotency_key text, p_customer_reference text default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_sale_id uuid;
  v_existing_sale public.card_sales%rowtype;
  v_remaining integer := p_quantity;
  v_take integer;
  v_batch record;
  v_role text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select m.role into v_role from public.network_memberships m where m.network_id = p_network_id
    and m.user_id = auth.uid() and m.status = 'active';
  if v_role is null then raise exception 'Active network membership required'; end if;
  if v_role not in ('owner','admin','operator') then raise exception 'Role cannot sell cards'; end if;
  if v_role = 'operator' and not exists (select 1 from public.store_memberships sm
      where sm.store_id = p_store_id and sm.user_id = auth.uid() and sm.status = 'active'
      and sm.role in ('manager','operator')) then raise exception 'Operator is not assigned to this store'; end if;
  if not exists (select 1 from public.stores where id = p_store_id and network_id = p_network_id and status = 'active') then
    raise exception 'Store not found or inactive'; end if;
  if not exists (select 1 from public.card_products where id = p_product_id and network_id = p_network_id and is_active) then
    raise exception 'Card product not found or inactive'; end if;
  if p_quantity <= 0 or p_unit_price < 0 then raise exception 'Invalid sale quantity or price'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid idempotency key'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_network_id::text || ':' || p_idempotency_key,0));
  select * into v_existing_sale from public.card_sales
    where network_id = p_network_id and idempotency_key = p_idempotency_key;
  if found then
    if v_existing_sale.store_id <> p_store_id or v_existing_sale.product_id <> p_product_id
       or v_existing_sale.quantity <> p_quantity or v_existing_sale.unit_price <> p_unit_price
       or v_existing_sale.customer_reference is distinct from p_customer_reference then
      raise exception 'Sale idempotency key was reused with different details';
    end if;
    return v_existing_sale.id;
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_product_id::text,0));
  insert into public.card_sales(network_id, store_id, product_id, quantity, unit_price, customer_reference, idempotency_key, sold_by)
    values (p_network_id, p_store_id, p_product_id, p_quantity, p_unit_price, p_customer_reference, p_idempotency_key, auth.uid())
    returning id into v_sale_id;
  for v_batch in
    select b.id from public.card_batches b
    where b.network_id = p_network_id and b.product_id = p_product_id
    order by b.received_at, b.id for update of b
  loop
    exit when v_remaining = 0;
    select coalesce(sum(case when movement_type in ('receipt','adjustment_in','return') then quantity
      else -quantity end),0)::integer into v_take
      from public.card_inventory_movements where batch_id = v_batch.id;
    v_take := least(v_remaining, greatest(v_take,0));
    if v_take > 0 then
      insert into public.card_inventory_movements(network_id, batch_id, movement_type, quantity, reference_type, reference_id, idempotency_key, created_by)
        values (p_network_id, v_batch.id, 'sale', v_take, 'card_sale', v_sale_id,
          p_idempotency_key || ':' || v_batch.id::text, auth.uid());
      v_remaining := v_remaining - v_take;
    end if;
  end loop;
  if v_remaining > 0 then raise exception 'Insufficient card inventory'; end if;
  return v_sale_id;
end; $$;

alter table public.card_products enable row level security;
alter table public.card_batches enable row level security;
alter table public.card_inventory_movements enable row level security;
alter table public.card_sales enable row level security;
alter table public.payment_receipts enable row level security;
create policy card_products_read_member on public.card_products for select to authenticated using (public.live_net_can_access_operations(network_id));
create policy card_batches_read_member on public.card_batches for select to authenticated using (public.live_net_can_access_operations(network_id));
create policy card_movements_read_member on public.card_inventory_movements for select to authenticated using (public.live_net_can_access_operations(network_id));
create policy card_sales_read_member on public.card_sales for select to authenticated using (public.live_net_can_access_operations(network_id));
create policy payment_receipts_read_member on public.payment_receipts for select to authenticated using (public.live_net_can_access_operations(network_id));

revoke all on function public.live_net_record_card_payment(uuid,uuid,uuid,uuid,numeric,text,text,text) from public, anon;
grant execute on function public.live_net_record_card_payment(uuid,uuid,uuid,uuid,numeric,text,text,text) to authenticated;
revoke all on function public.live_net_receive_card_batch(uuid,uuid,text,integer,numeric,text) from public, anon;
revoke all on function public.live_net_sell_cards(uuid,uuid,uuid,integer,numeric,text,text) from public, anon;
grant execute on function public.live_net_receive_card_batch(uuid,uuid,text,integer,numeric,text) to authenticated;
grant execute on function public.live_net_sell_cards(uuid,uuid,uuid,integer,numeric,text,text) to authenticated;
grant select on public.card_products, public.card_batches, public.card_inventory_movements, public.card_batch_balances, public.card_sales, public.payment_receipts to authenticated;

commit;

-- ============================================================
-- supabase/fresh_start/005_device_sync.sql
-- ============================================================
-- LIVE NET fresh database: device identity and synchronization event feed
-- Depends only on 001_core_foundation.sql.
begin;

create table if not exists public.registered_devices (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  device_label text not null check (length(trim(device_label)) between 1 and 120),
  platform text not null check (platform in ('android','ios','web','desktop','other')),
  device_fingerprint text,
  status text not null default 'active' check (status in ('active','revoked')),
  last_seen_at timestamptz,
  created_at timestamptz not null default now(),
  unique (id, network_id)
);
create index if not exists registered_devices_user_idx on public.registered_devices(network_id, user_id, status);

create table if not exists public.sync_events (
  id bigint generated always as identity primary key,
  network_id uuid not null references public.networks(id) on delete cascade,
  device_id uuid not null,
  actor_user_id uuid not null references public.profiles(id),
  event_type text not null check (length(trim(event_type)) between 1 and 120),
  entity_type text not null check (length(trim(entity_type)) between 1 and 120),
  entity_id text not null check (length(trim(entity_id)) between 1 and 160),
  payload jsonb not null default '{}'::jsonb check (pg_column_size(payload) <= 65536),
  idempotency_key text not null check (length(trim(idempotency_key)) between 8 and 160),
  created_at timestamptz not null default now(),
  foreign key (device_id, network_id) references public.registered_devices(id, network_id),
  unique (network_id, idempotency_key)
);
create index if not exists sync_events_network_cursor_idx on public.sync_events(network_id, id);

create or replace function public.live_net_register_device(
  p_network_id uuid, p_device_label text, p_platform text, p_device_fingerprint text default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare v_device_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_member(p_network_id) then raise exception 'Active network membership required'; end if;
  if p_platform not in ('android','ios','web','desktop','other') then raise exception 'Unsupported platform'; end if;
  insert into public.registered_devices(network_id, user_id, device_label, platform, device_fingerprint, last_seen_at)
  values (p_network_id, auth.uid(), trim(p_device_label), p_platform, p_device_fingerprint, now())
  returning id into v_device_id;
  return v_device_id;
end; $$;

create or replace function public.live_net_publish_sync_event(
  p_network_id uuid, p_device_id uuid, p_event_type text, p_entity_type text,
  p_entity_id text, p_payload jsonb, p_idempotency_key text
) returns bigint language plpgsql security definer set search_path = '' as $$
declare v_event_id bigint;
begin
  if auth.uid() is null or not public.live_net_is_member(p_network_id) then raise exception 'Active network membership required'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid idempotency key'; end if;
  if not exists (select 1 from public.registered_devices d where d.id = p_device_id
      and d.network_id = p_network_id and d.user_id = auth.uid() and d.status = 'active') then
    raise exception 'Active device registration required';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_network_id::text || ':' || p_idempotency_key,0));
  select id into v_event_id from public.sync_events where network_id = p_network_id and idempotency_key = p_idempotency_key;
  if v_event_id is not null then
    if not exists (select 1 from public.sync_events where id = v_event_id
      and device_id = p_device_id and event_type = trim(p_event_type)
      and entity_type = trim(p_entity_type) and entity_id = trim(p_entity_id)
      and payload = coalesce(p_payload,'{}'::jsonb)) then
      raise exception 'Sync idempotency key was reused with different event details';
    end if;
    return v_event_id;
  end if;
  insert into public.sync_events(network_id, device_id, actor_user_id, event_type, entity_type, entity_id, payload, idempotency_key)
  values (p_network_id, p_device_id, auth.uid(), trim(p_event_type), trim(p_entity_type), trim(p_entity_id),
    coalesce(p_payload,'{}'::jsonb), p_idempotency_key) returning id into v_event_id;
  update public.registered_devices set last_seen_at = now() where id = p_device_id and network_id = p_network_id;
  return v_event_id;
end; $$;

create or replace function public.live_net_sync_events_since(p_network_id uuid, p_after_id bigint default 0, p_limit integer default 200)
returns setof public.sync_events language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not public.live_net_is_member(p_network_id) then raise exception 'Active network membership required'; end if;
  return query select e.* from public.sync_events e where e.network_id = p_network_id and e.id > greatest(p_after_id,0)
    order by e.id limit least(greatest(p_limit,1),500);
end; $$;

alter table public.registered_devices enable row level security;
alter table public.sync_events enable row level security;
create policy devices_read_member on public.registered_devices for select to authenticated using (public.live_net_is_member(network_id));
create policy sync_events_read_member on public.sync_events for select to authenticated using (public.live_net_is_member(network_id));

revoke all on function public.live_net_register_device(uuid,text,text,text) from public, anon;
revoke all on function public.live_net_publish_sync_event(uuid,uuid,text,text,text,jsonb,text) from public, anon;
revoke all on function public.live_net_sync_events_since(uuid,bigint,integer) from public, anon;
grant execute on function public.live_net_register_device(uuid,text,text,text) to authenticated;
grant execute on function public.live_net_publish_sync_event(uuid,uuid,text,text,text,jsonb,text) to authenticated;
grant execute on function public.live_net_sync_events_since(uuid,bigint,integer) to authenticated;
grant select on public.registered_devices, public.sync_events to authenticated;

create or replace function public.live_net_revoke_device(p_network_id uuid, p_device_id uuid)
returns void language plpgsql security definer set search_path = '' as $ln_revoke$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.live_net_is_admin(p_network_id) and not exists (
    select 1 from public.registered_devices d where d.id = p_device_id
      and d.network_id = p_network_id and d.user_id = auth.uid()
  ) then raise exception 'Not authorized to revoke this device'; end if;
  update public.registered_devices set status = 'revoked'
    where id = p_device_id and network_id = p_network_id and status = 'active';
end; $ln_revoke$;
revoke all on function public.live_net_revoke_device(uuid,uuid) from public, anon;
grant execute on function public.live_net_revoke_device(uuid,uuid) to authenticated;

-- Enable Postgres Changes for the sync feed when the standard Supabase publication exists.
do $ln_publication$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'sync_events'
     ) then
    execute 'alter publication supabase_realtime add table public.sync_events';
  end if;
end $ln_publication$;

commit;

-- ============================================================
-- supabase/fresh_start/006_maintenance_allocation.sql
-- ============================================================
-- LIVE NET fresh database: configurable maintenance and development allocation
-- Depends on 001_core_foundation.sql and 003_financial_ledger.sql.
begin;

alter table public.financial_accounts drop constraint if exists financial_accounts_account_type_check;
alter table public.financial_accounts add constraint financial_accounts_account_type_check
  check (account_type in ('network','maintenance','personal','operational','income','expense'));

-- Extend financial account creation to the full account type set.
create or replace function public.live_net_create_financial_account(
  p_network_id uuid, p_account_type text, p_name text, p_owner_user_id uuid default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_account$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_account_type not in ('network','maintenance','personal','operational','income','expense') then raise exception 'Unsupported financial account type'; end if;
  if p_name is null or length(trim(p_name)) not between 1 and 120 then raise exception 'Invalid financial account name'; end if;
  if p_account_type = 'personal' and p_owner_user_id is null then raise exception 'Personal account owner is required'; end if;
  if p_account_type <> 'personal' and p_owner_user_id is not null then raise exception 'Only personal accounts may have a personal owner'; end if;
  if p_owner_user_id is not null and not exists (select 1 from public.network_memberships where network_id = p_network_id and user_id = p_owner_user_id and status = 'active') then raise exception 'Personal account owner must be an active network member'; end if;
  insert into public.financial_accounts(network_id, account_type, name, owner_user_id)
    values (p_network_id, p_account_type, trim(p_name), p_owner_user_id) returning id into v_id;
  return v_id;
end; $ln_account$;

-- Final bootstrap definition includes the complete standard account set.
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
    values (v_network_id, 'network', 'الحساب العام'),
           (v_network_id, 'maintenance', 'حساب صيانة وتطوير الشبكة'),
           (v_network_id, 'income', 'إيرادات المبيعات'),
           (v_network_id, 'expense', 'مصروفات الشبكة');
  return v_network_id;
end; $ln_bootstrap$;

create table if not exists public.maintenance_allocations (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  source_account_id uuid not null references public.financial_accounts(id),
  maintenance_account_id uuid not null references public.financial_accounts(id),
  profit_base numeric(18,2) not null check (profit_base > 0),
  allocation_percent numeric(5,2) not null check (allocation_percent between 0 and 100),
  allocated_amount numeric(18,2) not null check (allocated_amount > 0),
  period_start date,
  period_end date,
  financial_transaction_id uuid not null references public.financial_transactions(id),
  idempotency_key text not null check (length(trim(idempotency_key)) between 8 and 160),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  check (period_start is null or period_end is null or period_end >= period_start),
  unique (network_id, idempotency_key)
);

create or replace function public.live_net_allocate_maintenance_fund(
  p_network_id uuid, p_source_account_id uuid, p_maintenance_account_id uuid,
  p_profit_base numeric, p_idempotency_key text,
  p_period_start date default null, p_period_end date default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_maintenance$
declare
  v_percent numeric(5,2);
  v_amount numeric(18,2);
  v_tx_id uuid;
  v_existing uuid;
  v_source_balance numeric(18,2);
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_profit_base is null or p_profit_base <= 0 then raise exception 'Profit base must be positive'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid idempotency key'; end if;
  select maintenance_allocation_percent into v_percent from public.network_settings where network_id = p_network_id;
  if v_percent is null then raise exception 'Maintenance allocation percentage has not been configured'; end if;
  if p_source_account_id = p_maintenance_account_id then raise exception 'Source and maintenance accounts must differ'; end if;
  if not exists (select 1 from public.financial_accounts where id = p_source_account_id and network_id = p_network_id and is_active and account_type in ('network','operational')) then raise exception 'Invalid source account'; end if;
  if not exists (select 1 from public.financial_accounts where id = p_maintenance_account_id and network_id = p_network_id and is_active and account_type = 'maintenance') then raise exception 'Invalid maintenance account'; end if;
  v_amount := round(p_profit_base * v_percent / 100, 2);
  if v_amount <= 0 then raise exception 'Calculated allocation is zero'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_network_id::text || ':' || p_idempotency_key,0));
  select financial_transaction_id into v_existing from public.maintenance_allocations where network_id = p_network_id and idempotency_key = p_idempotency_key;
  if v_existing is not null then
    if not exists (select 1 from public.maintenance_allocations where network_id = p_network_id
      and idempotency_key = p_idempotency_key and source_account_id = p_source_account_id
      and maintenance_account_id = p_maintenance_account_id and profit_base = p_profit_base
      and allocation_percent = v_percent and allocated_amount = v_amount
      and period_start is not distinct from p_period_start and period_end is not distinct from p_period_end) then
      raise exception 'Maintenance allocation idempotency key was reused with different details';
    end if;
    return v_existing;
  end if;
  select coalesce(sum(debit_amount-credit_amount),0) into v_source_balance from public.financial_postings where network_id=p_network_id and account_id=p_source_account_id;
  if v_source_balance < v_amount then raise exception 'Insufficient balance in the source account for maintenance allocation'; end if;
  insert into public.financial_transactions(network_id, transaction_type, description, reference, idempotency_key, created_by)
    values (p_network_id, 'maintenance_allocation', 'Allocation to maintenance and development fund',
      coalesce(p_period_start::text || ' - ' || p_period_end::text, 'Profit allocation'), 'maintenance:' || md5(p_idempotency_key), auth.uid())
    returning id into v_tx_id;
  insert into public.financial_postings(network_id, transaction_id, account_id, debit_amount, credit_amount)
    values (p_network_id, v_tx_id, p_source_account_id, v_amount, 0),
           (p_network_id, v_tx_id, p_maintenance_account_id, 0, v_amount);
  insert into public.maintenance_allocations(network_id, source_account_id, maintenance_account_id, profit_base, allocation_percent, allocated_amount, period_start, period_end, financial_transaction_id, idempotency_key, created_by)
    values (p_network_id, p_source_account_id, p_maintenance_account_id, p_profit_base, v_percent, v_amount, p_period_start, p_period_end, v_tx_id, p_idempotency_key, auth.uid());
  return v_tx_id;
end; $ln_maintenance$;

alter table public.maintenance_allocations enable row level security;
create policy maintenance_allocations_read_member on public.maintenance_allocations for select to authenticated using (public.live_net_can_access_operations(network_id));
revoke all on function public.live_net_allocate_maintenance_fund(uuid,uuid,uuid,numeric,text,date,date) from public, anon;
grant execute on function public.live_net_allocate_maintenance_fund(uuid,uuid,uuid,numeric,text,date,date) to authenticated;
grant select on public.maintenance_allocations to authenticated;

commit;

-- ============================================================
-- supabase/fresh_start/007_integrity_and_append_only.sql
-- ============================================================
-- LIVE NET fresh database: ledger integrity and append-only protection
-- Depends on 001_core_foundation.sql, 002_inventory_ledger.sql, 003_financial_ledger.sql, 004_cards_and_sales.sql, 005_device_sync.sql, 006_maintenance_allocation.sql.
begin;

alter table public.financial_accounts add constraint financial_accounts_id_network_uq unique (id, network_id);
alter table public.financial_postings add constraint financial_postings_account_network_fk
  foreign key (account_id, network_id) references public.financial_accounts(id, network_id);
alter table public.payment_receipts add constraint payment_receipts_account_network_fk
  foreign key (account_id, network_id) references public.financial_accounts(id, network_id);
alter table public.maintenance_allocations add constraint maintenance_allocations_id_network_uq unique (id, network_id);
alter table public.maintenance_allocations add constraint maintenance_allocations_source_network_fk
  foreign key (source_account_id, network_id) references public.financial_accounts(id, network_id);
alter table public.maintenance_allocations add constraint maintenance_allocations_target_network_fk
  foreign key (maintenance_account_id, network_id) references public.financial_accounts(id, network_id);
alter table public.maintenance_allocations add constraint maintenance_allocations_transaction_network_fk
  foreign key (financial_transaction_id, network_id) references public.financial_transactions(id, network_id);

create or replace function public.live_net_reject_ledger_mutation()
returns trigger language plpgsql set search_path = '' as $$
begin
  raise exception 'Ledger records are append-only; post a correcting or reversal transaction instead';
end; $$;

drop trigger if exists financial_transactions_append_only on public.financial_transactions;
create trigger financial_transactions_append_only before update or delete on public.financial_transactions
for each row execute function public.live_net_reject_ledger_mutation();
drop trigger if exists financial_postings_append_only on public.financial_postings;
create trigger financial_postings_append_only before update or delete on public.financial_postings
for each row execute function public.live_net_reject_ledger_mutation();
drop trigger if exists stock_movements_append_only on public.stock_movements;
create trigger stock_movements_append_only before update or delete on public.stock_movements
for each row execute function public.live_net_reject_ledger_mutation();
drop trigger if exists card_inventory_movements_append_only on public.card_inventory_movements;
create trigger card_inventory_movements_append_only before update or delete on public.card_inventory_movements
for each row execute function public.live_net_reject_ledger_mutation();
drop trigger if exists sync_events_append_only on public.sync_events;
create trigger sync_events_append_only before update or delete on public.sync_events
for each row execute function public.live_net_reject_ledger_mutation();
drop trigger if exists audit_events_append_only on public.audit_events;
create trigger audit_events_append_only before update or delete on public.audit_events
for each row execute function public.live_net_reject_ledger_mutation();

revoke all on function public.live_net_reject_ledger_mutation() from public, anon, authenticated;

commit;

-- ============================================================
-- supabase/fresh_start/008_management_rpcs.sql
-- ============================================================
-- LIVE NET fresh database: controlled management RPCs for core records and access.
-- Depends on 001 through 007.
begin;

create or replace function public.live_net_create_store(p_network_id uuid, p_name text)
returns uuid language plpgsql security definer set search_path = '' as $ln_store$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_name is null or length(trim(p_name)) not between 1 and 120 then raise exception 'Invalid store name'; end if;
  insert into public.stores(network_id, name) values (p_network_id, trim(p_name)) returning id into v_id;
  return v_id;
end; $ln_store$;

create or replace function public.live_net_create_inventory_item(
  p_network_id uuid, p_name text, p_unit text default 'piece', p_sku text default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_item$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_name is null or length(trim(p_name)) not between 1 and 160 then raise exception 'Invalid inventory item name'; end if;
  insert into public.inventory_items(network_id, name, unit, sku)
    values (p_network_id, trim(p_name), coalesce(nullif(trim(p_unit),''),'piece'), nullif(trim(p_sku),'')) returning id into v_id;
  return v_id;
end; $ln_item$;

create or replace function public.live_net_create_card_product(
  p_network_id uuid, p_name text, p_denomination numeric, p_validity_days integer default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_card$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_name is null or length(trim(p_name)) not between 1 and 160 or p_denomination is null or p_denomination <= 0 then raise exception 'Invalid card product details'; end if;
  insert into public.card_products(network_id, name, denomination, validity_days)
    values (p_network_id, trim(p_name), p_denomination, p_validity_days) returning id into v_id;
  return v_id;
end; $ln_card$;

create or replace function public.live_net_create_personal_account(
  p_network_id uuid, p_owner_user_id uuid, p_name text
) returns uuid language plpgsql security definer set search_path = '' as $ln_personal$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_owner_user_id is null or not exists (select 1 from public.network_memberships
    where network_id = p_network_id and user_id = p_owner_user_id and status = 'active') then
    raise exception 'Personal account owner must be an active network member';
  end if;
  if p_name is null or length(trim(p_name)) not between 1 and 120 then raise exception 'Invalid personal account name'; end if;
  insert into public.financial_accounts(network_id, account_type, name, owner_user_id)
    values (p_network_id, 'personal', trim(p_name), p_owner_user_id) returning id into v_id;
  return v_id;
end; $ln_personal$;

create or replace function public.live_net_add_network_member(
  p_network_id uuid, p_user_id uuid, p_role text default 'operator'
) returns uuid language plpgsql security definer set search_path = '' as $ln_member$
declare v_id uuid; v_actor_role text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select role into v_actor_role from public.network_memberships
    where network_id = p_network_id and user_id = auth.uid() and status = 'active';
  if v_actor_role not in ('owner','admin') or v_actor_role is null then raise exception 'Network administrator permission required'; end if;
  if p_role not in ('admin','operator','viewer') then raise exception 'Unsupported member role'; end if;
  if p_role = 'admin' and v_actor_role <> 'owner' then raise exception 'Only the owner can assign administrator access'; end if;
  if exists (select 1 from public.network_memberships where network_id = p_network_id and user_id = p_user_id and role = 'owner') then
    raise exception 'The owner membership cannot be changed by this function';
  end if;
  if v_actor_role <> 'owner' and exists (select 1 from public.network_memberships where network_id = p_network_id and user_id = p_user_id and role = 'admin') then
    raise exception 'Only the owner can change administrator membership';
  end if;
  if not exists (select 1 from public.profiles where id = p_user_id) then raise exception 'User profile not found'; end if;
  insert into public.network_memberships(network_id, user_id, role, status)
    values (p_network_id, p_user_id, p_role, 'active')
    on conflict (network_id, user_id) do update set role = excluded.role, status = 'active'
    returning id into v_id;
  return v_id;
end; $ln_member$;

create or replace function public.live_net_add_store_member(
  p_network_id uuid, p_store_id uuid, p_user_id uuid, p_role text default 'operator'
) returns uuid language plpgsql security definer set search_path = '' as $ln_store_member$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_role not in ('manager','operator','viewer') then raise exception 'Unsupported store role'; end if;
  if not exists (select 1 from public.stores where id = p_store_id and network_id = p_network_id) then raise exception 'Store not found in this network'; end if;
  if not exists (select 1 from public.network_memberships where network_id = p_network_id and user_id = p_user_id and status = 'active') then raise exception 'User must be an active network member'; end if;
  insert into public.store_memberships(store_id, user_id, role, status)
    values (p_store_id, p_user_id, p_role, 'active')
    on conflict (store_id, user_id) do update set role = excluded.role, status = 'active'
    returning id into v_id;
  return v_id;
end; $ln_store_member$;

create or replace function public.live_net_update_network_settings(
  p_network_id uuid, p_maintenance_percent numeric, p_personal_split_a numeric,
  p_personal_split_b numeric, p_settings jsonb default null
) returns void language plpgsql security definer set search_path = '' as $ln_settings$
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_maintenance_percent is not null and (p_maintenance_percent < 0 or p_maintenance_percent > 100) then raise exception 'Invalid maintenance allocation percentage'; end if;
  if p_personal_split_a is not null and (p_personal_split_a < 0 or p_personal_split_a > 100) then raise exception 'Invalid first personal split percentage'; end if;
  if p_personal_split_b is not null and (p_personal_split_b < 0 or p_personal_split_b > 100) then raise exception 'Invalid second personal split percentage'; end if;
  if p_settings is not null and jsonb_typeof(p_settings) <> 'object' then raise exception 'Settings payload must be a JSON object'; end if;
  insert into public.network_settings(network_id, maintenance_allocation_percent, personal_account_split_a, personal_account_split_b, settings)
    values (p_network_id, p_maintenance_percent, p_personal_split_a, p_personal_split_b, coalesce(p_settings,'{}'::jsonb))
    on conflict (network_id) do update set maintenance_allocation_percent = excluded.maintenance_allocation_percent,
      personal_account_split_a = excluded.personal_account_split_a, personal_account_split_b = excluded.personal_account_split_b,
      settings = case when p_settings is null then public.network_settings.settings else excluded.settings end;
end; $ln_settings$;

create or replace function public.live_net_write_audit_event(
  p_network_id uuid, p_event_type text, p_entity_type text default null,
  p_entity_id text default null, p_event_data jsonb default '{}'::jsonb
) returns bigint language plpgsql security definer set search_path = '' as $ln_audit$
declare v_id bigint;
begin
  if auth.uid() is null or not public.live_net_is_member(p_network_id) then raise exception 'Active network membership required'; end if;
  if not public.live_net_is_admin(p_network_id) and not exists (select 1 from public.network_memberships
    where network_id = p_network_id and user_id = auth.uid() and status = 'active' and role = 'operator') then
    raise exception 'Not authorized to write audit events';
  end if;
  if p_event_type is null or length(trim(p_event_type)) not between 1 and 120 then raise exception 'Invalid audit event type'; end if;
  if pg_column_size(coalesce(p_event_data,'{}'::jsonb)) > 16384 then raise exception 'Audit event payload is too large'; end if;
  insert into public.audit_events(network_id, actor_user_id, event_type, entity_type, entity_id, event_data)
    values (p_network_id, auth.uid(), trim(p_event_type), p_entity_type, p_entity_id, coalesce(p_event_data,'{}'::jsonb))
    returning id into v_id;
  return v_id;
end; $ln_audit$;

revoke all on function public.live_net_update_network_settings(uuid,numeric,numeric,numeric,jsonb) from public, anon;
revoke all on function public.live_net_write_audit_event(uuid,text,text,text,jsonb) from public, anon;
grant execute on function public.live_net_update_network_settings(uuid,numeric,numeric,numeric,jsonb) to authenticated;
grant execute on function public.live_net_write_audit_event(uuid,text,text,text,jsonb) to authenticated;

revoke all on function public.live_net_create_store(uuid,text) from public, anon;
revoke all on function public.live_net_create_inventory_item(uuid,text,text,text) from public, anon;
revoke all on function public.live_net_create_card_product(uuid,text,numeric,integer) from public, anon;
revoke all on function public.live_net_create_personal_account(uuid,uuid,text) from public, anon;
revoke all on function public.live_net_add_network_member(uuid,uuid,text) from public, anon;
revoke all on function public.live_net_add_store_member(uuid,uuid,uuid,text) from public, anon;
grant execute on function public.live_net_create_store(uuid,text) to authenticated;
grant execute on function public.live_net_create_inventory_item(uuid,text,text,text) to authenticated;
grant execute on function public.live_net_create_card_product(uuid,text,numeric,integer) to authenticated;
grant execute on function public.live_net_create_personal_account(uuid,uuid,text) to authenticated;
grant execute on function public.live_net_add_network_member(uuid,uuid,text) to authenticated;
grant execute on function public.live_net_add_store_member(uuid,uuid,uuid,text) to authenticated;

commit;

-- ============================================================
-- supabase/fresh_start/009_store_operations.sql
-- ============================================================
-- LIVE NET fresh schema: store metadata, store access requests and store orders.
-- Depends on 001 through 008. No legacy schema objects are used.
begin;

alter table public.stores add column if not exists contact_name text;
alter table public.stores add column if not exists phone text;

create table if not exists public.store_access_requests (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  applicant_user_id uuid not null references public.profiles(id) on delete cascade,
  store_name text not null check (length(trim(store_name)) between 1 and 120),
  contact_name text, phone text,
  status text not null default 'pending' check (status in ('pending','approved','rejected','cancelled')),
  review_note text, reviewed_by uuid references public.profiles(id), reviewed_at timestamptz,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create unique index if not exists store_access_requests_one_pending_uq on public.store_access_requests(network_id,applicant_user_id) where status='pending';
create index if not exists store_access_requests_network_idx on public.store_access_requests(network_id,status,created_at);

create table if not exists public.store_orders (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  store_id uuid not null,
  item_description text not null check (length(trim(item_description)) between 1 and 500),
  quantity integer not null check (quantity > 0),
  total_amount numeric(18,2) not null check (total_amount >= 0),
  status text not null default 'pending' check (status in ('pending','approved','rejected','cancelled')),
  rejection_reason text, client_request_id text not null,
  created_by uuid not null references public.profiles(id),
  reviewed_by uuid references public.profiles(id), reviewed_at timestamptz,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  foreign key (store_id,network_id) references public.stores(id,network_id),
  unique (network_id,client_request_id), unique (id,network_id)
);
create index if not exists store_orders_network_time_idx on public.store_orders(network_id,created_at desc);
create index if not exists store_orders_store_time_idx on public.store_orders(store_id,created_at desc);

alter table public.store_access_requests enable row level security;
alter table public.store_orders enable row level security;
create policy store_access_requests_read_self_or_admin on public.store_access_requests for select to authenticated
  using (applicant_user_id = auth.uid() or public.live_net_is_admin(network_id));
create policy profiles_read_network_admin on public.profiles for select to authenticated
  using (
    exists(select 1 from public.network_memberships m where m.user_id=profiles.id and public.live_net_is_admin(m.network_id))
    or exists(select 1 from public.store_access_requests r where r.applicant_user_id=profiles.id and public.live_net_is_admin(r.network_id))
  );
create policy store_orders_read_member on public.store_orders for select to authenticated using (public.live_net_is_member(network_id));
grant select on public.store_access_requests, public.store_orders to authenticated;

create or replace function public.live_net_create_store(
  p_network_id uuid, p_store_id uuid, p_name text, p_contact_name text default null, p_phone text default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_create_store$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_name is null or length(trim(p_name)) not between 1 and 120 then raise exception 'Invalid store name'; end if;
  insert into public.stores(id,network_id,name,contact_name,phone)
    values (coalesce(p_store_id,public.gen_random_uuid()),p_network_id,trim(p_name),nullif(trim(p_contact_name),''),nullif(trim(p_phone),''))
    on conflict (id) do update set name=excluded.name,contact_name=excluded.contact_name,phone=excluded.phone,status='active'
      where public.stores.network_id=excluded.network_id
    returning id into v_id;
  if v_id is null then raise exception 'Store id already belongs to another network'; end if;
  return v_id;
end; $ln_create_store$;

create or replace function public.live_net_archive_store(p_network_id uuid,p_store_id uuid)
returns void language plpgsql security definer set search_path = '' as $ln_archive_store$
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  update public.stores set status='archived' where id=p_store_id and network_id=p_network_id;
  if not found then raise exception 'Store not found'; end if;
  update public.store_memberships set status='suspended' where store_id=p_store_id and status='active';
end; $ln_archive_store$;

create or replace function public.live_net_submit_store_order(
  p_store_id uuid,p_client_request_id text,p_item_description text,p_quantity integer,p_total_amount numeric
) returns uuid language plpgsql security definer set search_path = '' as $ln_submit_order$
declare v_network_id uuid; v_id uuid; v_role text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select network_id into v_network_id from public.stores where id=p_store_id and status='active';
  if v_network_id is null then raise exception 'Active store not found'; end if;
  select role into v_role from public.network_memberships where network_id=v_network_id and user_id=auth.uid() and status='active';
  if v_role is null or (v_role not in ('owner','admin') and not exists (select 1 from public.store_memberships where store_id=p_store_id and user_id=auth.uid() and status='active' and role in ('manager','operator'))) then raise exception 'Not authorized for this store'; end if;
  if p_client_request_id is null or length(trim(p_client_request_id)) not between 8 and 160 then raise exception 'Invalid request id'; end if;
  if p_quantity is null or p_quantity<=0 or p_total_amount is null or p_total_amount<0 then raise exception 'Invalid order quantity or amount'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_network_id::text||':'||p_client_request_id,0));
  select id into v_id from public.store_orders where network_id=v_network_id and client_request_id=p_client_request_id;
  if v_id is not null then
    if not exists(select 1 from public.store_orders where id=v_id and store_id=p_store_id and item_description=trim(p_item_description) and quantity=p_quantity and total_amount=p_total_amount) then raise exception 'Order request id reused with different details'; end if;
    return v_id;
  end if;
  insert into public.store_orders(network_id,store_id,item_description,quantity,total_amount,client_request_id,created_by)
    values(v_network_id,p_store_id,trim(p_item_description),p_quantity,p_total_amount,p_client_request_id,auth.uid()) returning id into v_id;
  return v_id;
end; $ln_submit_order$;

create or replace function public.live_net_review_store_order(p_order_id uuid,p_approve boolean,p_rejection_reason text default null)
returns void language plpgsql security definer set search_path = '' as $ln_review_order$
declare v_network_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select network_id into v_network_id from public.store_orders where id=p_order_id for update;
  if v_network_id is null then raise exception 'Order not found'; end if;
  if not public.live_net_is_admin(v_network_id) then raise exception 'Network administrator permission required'; end if;
  update public.store_orders set status=case when p_approve then 'approved' else 'rejected' end,
    rejection_reason=case when p_approve then null else nullif(trim(p_rejection_reason),'') end, reviewed_by=auth.uid(),reviewed_at=now(),updated_at=now()
    where id=p_order_id and status='pending';
  if not found then raise exception 'Only pending orders can be reviewed'; end if;
end; $ln_review_order$;

create or replace function public.live_net_list_joinable_networks()
returns table(network_id uuid,network_name text,currency_code char(3))
language sql stable security definer set search_path = '' as $ln_joinable$
  select n.id,n.name,n.currency_code from public.networks n
  where n.status='active' and auth.uid() is not null
    and not exists(select 1 from public.network_memberships m where m.network_id=n.id and m.user_id=auth.uid() and m.status='active')
  order by n.created_at desc;
 $ln_joinable$;

create or replace function public.live_net_submit_store_access_request(
  p_network_id uuid,p_store_name text,p_contact_name text,p_phone text
) returns uuid language plpgsql security definer set search_path = '' as $ln_submit_access$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not exists(select 1 from public.networks where id=p_network_id and status='active') then raise exception 'Active network not found'; end if;
  if exists(select 1 from public.network_memberships where network_id=p_network_id and user_id=auth.uid() and status='active') then raise exception 'User is already a network member'; end if;
  if p_store_name is null or length(trim(p_store_name)) not between 1 and 120 then raise exception 'Invalid store name'; end if;
  insert into public.store_access_requests(network_id,applicant_user_id,store_name,contact_name,phone)
    values(p_network_id,auth.uid(),trim(p_store_name),nullif(trim(p_contact_name),''),nullif(trim(p_phone),''))
    returning id into v_id;
  return v_id;
end; $ln_submit_access$;

create or replace function public.live_net_review_store_access_request(p_request_id uuid,p_approve boolean,p_review_note text default null)
returns uuid language plpgsql security definer set search_path = '' as $ln_review_access$
declare v_req public.store_access_requests%rowtype; v_store_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select * into v_req from public.store_access_requests where id=p_request_id for update;
  if not found then raise exception 'Store access request not found'; end if;
  if not public.live_net_is_admin(v_req.network_id) then raise exception 'Network administrator permission required'; end if;
  if v_req.status<>'pending' then raise exception 'Only pending requests can be reviewed'; end if;
  if exists(select 1 from public.network_memberships where network_id=v_req.network_id and user_id=v_req.applicant_user_id and role in ('owner','admin')) then raise exception 'Owner or administrator membership cannot be replaced by an access request'; end if;
  if p_approve then
    insert into public.stores(network_id,name,contact_name,phone) values(v_req.network_id,v_req.store_name,v_req.contact_name,v_req.phone) returning id into v_store_id;
    insert into public.network_memberships(network_id,user_id,role,status) values(v_req.network_id,v_req.applicant_user_id,'operator','active')
      on conflict(network_id,user_id) do update set role='operator',status='active';
    insert into public.store_memberships(store_id,user_id,role,status) values(v_store_id,v_req.applicant_user_id,'manager','active')
      on conflict(store_id,user_id) do update set role='manager',status='active';
  end if;
  update public.store_access_requests set status=case when p_approve then 'approved' else 'rejected' end,
    review_note=nullif(trim(p_review_note),''),reviewed_by=auth.uid(),reviewed_at=now(),updated_at=now() where id=p_request_id;
  return v_store_id;
end; $ln_review_access$;

revoke all on function public.live_net_list_joinable_networks() from public,anon;
revoke all on function public.live_net_submit_store_access_request(uuid,text,text,text) from public,anon;
revoke all on function public.live_net_review_store_access_request(uuid,boolean,text) from public,anon;
grant execute on function public.live_net_list_joinable_networks() to authenticated;
grant execute on function public.live_net_submit_store_access_request(uuid,text,text,text) to authenticated;
grant execute on function public.live_net_review_store_access_request(uuid,boolean,text) to authenticated;

create or replace function public.live_net_set_network_member_status(p_network_id uuid,p_user_id uuid,p_status text)
returns void language plpgsql security definer set search_path = '' as $ln_member_status$
declare v_actor_role text; v_target_role text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select role into v_actor_role from public.network_memberships where network_id=p_network_id and user_id=auth.uid() and status='active';
  select role into v_target_role from public.network_memberships where network_id=p_network_id and user_id=p_user_id;
  if v_actor_role not in ('owner','admin') or v_actor_role is null then raise exception 'Network administrator permission required'; end if;
  if v_target_role is null then raise exception 'Network member not found'; end if;
  if v_target_role='owner' then raise exception 'Owner membership cannot be suspended'; end if;
  if v_target_role='admin' and v_actor_role<>'owner' then raise exception 'Only the owner can suspend an administrator'; end if;
  if p_status not in ('active','suspended') then raise exception 'Unsupported membership status'; end if;
  update public.network_memberships set status=p_status where network_id=p_network_id and user_id=p_user_id;
end; $ln_member_status$;
create or replace function public.live_net_review_store_access_request_as_role(
  p_request_id uuid,p_approve boolean,p_role text default 'operator',p_review_note text default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_review_access_role$
declare v_req public.store_access_requests%rowtype;v_store_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_role not in ('operator','viewer') then raise exception 'Unsupported applicant role'; end if;
  select * into v_req from public.store_access_requests where id=p_request_id for update;
  if not found then raise exception 'Store access request not found'; end if;
  if not public.live_net_is_admin(v_req.network_id) then raise exception 'Network administrator permission required'; end if;
  if v_req.status<>'pending' then raise exception 'Only pending requests can be reviewed'; end if;
  if exists(select 1 from public.network_memberships where network_id=v_req.network_id and user_id=v_req.applicant_user_id and role in ('owner','admin')) then raise exception 'Owner or administrator membership cannot be replaced by an access request'; end if;
  if p_approve then
    if p_role='operator' then
      insert into public.stores(network_id,name,contact_name,phone) values(v_req.network_id,v_req.store_name,v_req.contact_name,v_req.phone) returning id into v_store_id;
    end if;
    insert into public.network_memberships(network_id,user_id,role,status) values(v_req.network_id,v_req.applicant_user_id,p_role,'active')
      on conflict(network_id,user_id) do update set role=excluded.role,status='active';
    if v_store_id is not null then
      insert into public.store_memberships(store_id,user_id,role,status) values(v_store_id,v_req.applicant_user_id,'manager','active')
        on conflict(store_id,user_id) do update set role='manager',status='active';
    end if;
  end if;
  update public.store_access_requests set status=case when p_approve then 'approved' else 'rejected' end,
    review_note=nullif(trim(p_review_note),''),reviewed_by=auth.uid(),reviewed_at=now(),updated_at=now() where id=p_request_id;
  return v_store_id;
end; $ln_review_access_role$;

create or replace function public.live_net_approve_network_access_request(p_network_id uuid,p_user_id uuid,p_role text)
returns uuid language plpgsql security definer set search_path = '' as $ln_approve_network_access$
declare v_request_id uuid;
begin
  if not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  select id into v_request_id from public.store_access_requests where network_id=p_network_id and applicant_user_id=p_user_id and status='pending' order by created_at desc limit 1;
  if v_request_id is null then raise exception 'Pending access request not found'; end if;
  return public.live_net_review_store_access_request_as_role(v_request_id,true,p_role,null);
end; $ln_approve_network_access$;

revoke all on function public.live_net_review_store_access_request_as_role(uuid,boolean,text,text) from public,anon;
revoke all on function public.live_net_approve_network_access_request(uuid,uuid,text) from public,anon;
grant execute on function public.live_net_review_store_access_request_as_role(uuid,boolean,text,text) to authenticated;
grant execute on function public.live_net_approve_network_access_request(uuid,uuid,text) to authenticated;

revoke all on function public.live_net_set_network_member_status(uuid,uuid,text) from public,anon;
grant execute on function public.live_net_set_network_member_status(uuid,uuid,text) to authenticated;

revoke all on function public.live_net_create_store(uuid,uuid,text,text,text) from public,anon;
revoke all on function public.live_net_archive_store(uuid,uuid) from public,anon;
revoke all on function public.live_net_submit_store_order(uuid,text,text,integer,numeric) from public,anon;
revoke all on function public.live_net_review_store_order(uuid,boolean,text) from public,anon;
grant execute on function public.live_net_create_store(uuid,uuid,text,text,text) to authenticated;
grant execute on function public.live_net_archive_store(uuid,uuid) to authenticated;
grant execute on function public.live_net_submit_store_order(uuid,text,text,integer,numeric) to authenticated;
grant execute on function public.live_net_review_store_order(uuid,boolean,text) to authenticated;

commit;

-- ============================================================
-- supabase/fresh_start/010_card_store_inventory.sql
-- ============================================================
-- LIVE NET fresh schema: card stock held by stores and store-level sales.
-- Depends on 001 through 009.
begin;

create table if not exists public.card_store_movements (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  store_id uuid not null, product_id uuid not null, batch_id uuid not null,
  movement_type text not null check (movement_type in ('receipt','sale','adjustment_in','adjustment_out','return')),
  quantity integer not null check (quantity>0),
  reference_id uuid, idempotency_key text not null,
  created_by uuid not null references public.profiles(id), created_at timestamptz not null default now(),
  foreign key(store_id,network_id) references public.stores(id,network_id),
  foreign key(product_id,network_id) references public.card_products(id,network_id),
  foreign key(batch_id,network_id) references public.card_batches(id,network_id),
  unique(network_id,idempotency_key)
);
create index if not exists card_store_movements_store_idx on public.card_store_movements(store_id,product_id,created_at desc);
drop trigger if exists card_store_movements_append_only on public.card_store_movements;
create trigger card_store_movements_append_only before update or delete on public.card_store_movements
for each row execute function public.live_net_reject_ledger_mutation();

create or replace view public.card_store_balances with (security_invoker=true) as
select m.network_id,m.store_id,m.product_id,
  coalesce(sum(case when m.movement_type in ('receipt','adjustment_in','return') then m.quantity
                    when m.movement_type in ('sale','adjustment_out') then -m.quantity end),0)::bigint as quantity_available
from public.card_store_movements m group by m.network_id,m.store_id,m.product_id;

alter table public.card_store_movements enable row level security;
create policy card_store_movements_read_member on public.card_store_movements for select to authenticated using(public.live_net_can_access_operations(network_id));
grant select on public.card_store_movements,public.card_store_balances to authenticated;

create or replace function public.live_net_deliver_cards_to_store(
  p_batch_id uuid,p_store_id uuid,p_quantity integer,p_idempotency_key text
) returns uuid language plpgsql security definer set search_path = '' as $ln_deliver_cards$
declare v_network_id uuid; v_product_id uuid; v_batch_balance bigint; v_id uuid; v_role text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select network_id,product_id into v_network_id,v_product_id from public.card_batches where id=p_batch_id for update;
  if v_network_id is null then raise exception 'Card batch not found'; end if;
  if not public.live_net_is_admin(v_network_id) then raise exception 'Network administrator permission required'; end if;
  if not exists(select 1 from public.stores where id=p_store_id and network_id=v_network_id and status='active') then raise exception 'Active store not found'; end if;
  if p_quantity is null or p_quantity<=0 or p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid delivery details'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_network_id::text||':'||p_idempotency_key,0));
  select id into v_id from public.card_store_movements where network_id=v_network_id and idempotency_key=p_idempotency_key;
  if v_id is not null then
    if not exists(select 1 from public.card_store_movements where id=v_id and batch_id=p_batch_id and store_id=p_store_id and product_id=v_product_id and quantity=p_quantity and movement_type='receipt') then raise exception 'Delivery key reused with different details'; end if;
    return v_id;
  end if;
  select quantity_on_hand into v_batch_balance from public.card_batch_balances where batch_id=p_batch_id;
  if coalesce(v_batch_balance,0)<p_quantity then raise exception 'Insufficient central card stock'; end if;
  insert into public.card_inventory_movements(network_id,batch_id,movement_type,quantity,reference_type,reference_id,idempotency_key,created_by)
    values(v_network_id,p_batch_id,'sale',p_quantity,'store_delivery',p_store_id,'store-delivery:'||md5(p_idempotency_key),auth.uid());
  insert into public.card_store_movements(network_id,store_id,product_id,batch_id,movement_type,quantity,idempotency_key,created_by)
    values(v_network_id,p_store_id,v_product_id,p_batch_id,'receipt',p_quantity,p_idempotency_key,auth.uid()) returning id into v_id;
  return v_id;
end; $ln_deliver_cards$;

create or replace function public.live_net_sell_store_cards(
  p_store_id uuid,p_product_id uuid,p_quantity integer,p_unit_price numeric,p_idempotency_key text,p_customer_reference text default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_sell_store_cards$
declare v_network_id uuid; v_role text; v_available bigint; v_sale_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select network_id into v_network_id from public.stores where id=p_store_id and status='active';
  if v_network_id is null then raise exception 'Active store not found'; end if;
  select role into v_role from public.network_memberships where network_id=v_network_id and user_id=auth.uid() and status='active';
  if v_role not in ('owner','admin','operator') or v_role is null then raise exception 'Role cannot sell cards'; end if;
  if v_role='operator' and not exists(select 1 from public.store_memberships where store_id=p_store_id and user_id=auth.uid() and status='active' and role in ('manager','operator')) then raise exception 'Operator is not assigned to this store'; end if;
  if p_quantity is null or p_quantity<=0 or p_unit_price is null or p_unit_price<0 or p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid card sale details'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_network_id::text||':sale:'||p_idempotency_key,0));
  perform pg_advisory_xact_lock(hashtextextended(v_network_id::text||':'||p_store_id::text||':'||p_product_id::text,0));
  select id into v_sale_id from public.card_sales where network_id=v_network_id and idempotency_key=p_idempotency_key;
  if v_sale_id is not null then
    if not exists(select 1 from public.card_sales where id=v_sale_id and store_id=p_store_id and product_id=p_product_id
      and quantity=p_quantity and unit_price=p_unit_price and status='completed') then
      raise exception 'Sale key reused with different details';
    end if;
    return v_sale_id;
  end if;
  select quantity_available into v_available from public.card_store_balances where store_id=p_store_id and product_id=p_product_id;
  if coalesce(v_available,0)<p_quantity then raise exception 'Insufficient store card stock'; end if;
  insert into public.card_sales(network_id,store_id,product_id,quantity,unit_price,idempotency_key,customer_reference,sold_by)
    values(v_network_id,p_store_id,p_product_id,p_quantity,p_unit_price,p_idempotency_key,nullif(trim(p_customer_reference),''),auth.uid())
    returning id into v_sale_id;
  insert into public.card_store_movements(network_id,store_id,product_id,batch_id,movement_type,quantity,reference_id,idempotency_key,created_by)
  select v_network_id,p_store_id,p_product_id,x.batch_id,'sale',x.take,v_sale_id,
    'store-sale:'||md5(p_idempotency_key||':'||x.batch_id::text),auth.uid()
  from (
    select b.batch_id, least(b.quantity_on_hand,
      greatest(0,p_quantity-coalesce(sum(b.quantity_on_hand) over(order by b.received_at,b.batch_id rows between unbounded preceding and 1 preceding),0)))::integer as take
    from (select m.batch_id,cb.received_at,coalesce(sum(case when m.movement_type in ('receipt','adjustment_in','return') then m.quantity else -m.quantity end),0)::bigint as quantity_on_hand
      from public.card_store_movements m join public.card_batches cb on cb.id=m.batch_id
      where m.store_id=p_store_id and m.product_id=p_product_id group by m.batch_id,cb.received_at
      having coalesce(sum(case when m.movement_type in ('receipt','adjustment_in','return') then m.quantity else -m.quantity end),0)>0) b
  ) x where x.take>0;
  return v_sale_id;
end; $ln_sell_store_cards$;

-- Unified account entry, transfer, opening-balance and reversal RPCs.
create or replace view public.financial_account_balances with (security_invoker=true) as
select a.network_id,a.id as account_id,a.account_type,a.name,a.owner_user_id,
  coalesce(sum(case when a.account_type in ('income','personal') then p.credit_amount-p.debit_amount
    else p.debit_amount-p.credit_amount end),0)::numeric(18,2) as balance
from public.financial_accounts a left join public.financial_postings p on p.account_id=a.id and p.network_id=a.network_id
group by a.network_id,a.id,a.account_type,a.name,a.owner_user_id;

create or replace function public.live_net_post_account_entry(
  p_account_id uuid,p_entry_type text,p_amount numeric,p_description text,p_idempotency_key text
) returns uuid language plpgsql security definer set search_path = '' as $ln_account_entry$
declare v_network_id uuid;v_account_type text;v_cash_id uuid;v_income_id uuid;v_expense_id uuid;v_lines jsonb;v_tx_type text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select network_id,account_type into v_network_id,v_account_type from public.financial_accounts where id=p_account_id and is_active;
  if v_network_id is null then raise exception 'Active financial account not found'; end if;
  if not public.live_net_is_member(v_network_id) then raise exception 'Active network membership required'; end if;
  if not public.live_net_is_admin(v_network_id) and not exists(select 1 from public.network_memberships where network_id=v_network_id and user_id=auth.uid() and status='active' and role='operator') then raise exception 'Not authorized to post financial entries'; end if;
  if p_amount is null or p_amount<=0 then raise exception 'Amount must be positive'; end if;
  select id into v_cash_id from public.financial_accounts where network_id=v_network_id and account_type='network' and is_active order by created_at limit 1;
  if v_cash_id is null then raise exception 'Network cash account is missing'; end if;
  if p_account_id=v_cash_id and p_entry_type not in ('INCOME','EXPENSE') then raise exception 'Choose a non-cash account for this entry type'; end if;
  if p_entry_type='INCOME' then
    if v_account_type in ('expense') then raise exception 'Income cannot be posted to an expense account'; end if;
    if v_account_type='income' then v_income_id:=p_account_id; else
      select id into v_income_id from public.financial_accounts where network_id=v_network_id and account_type='income' and is_active order by created_at limit 1;
    end if;
    if v_income_id is null then raise exception 'Income account is missing'; end if;
    v_tx_type:='income';v_lines:=jsonb_build_array(jsonb_build_object('account_id',case when v_account_type='income' then v_cash_id else p_account_id end,'debit',p_amount,'credit',0),jsonb_build_object('account_id',v_income_id,'debit',0,'credit',p_amount));
  elsif p_entry_type='EXPENSE' then
    if v_account_type in ('income') then raise exception 'Expense cannot be posted to an income account'; end if;
    if v_account_type='expense' then v_expense_id:=p_account_id; else
      select id into v_expense_id from public.financial_accounts where network_id=v_network_id and account_type='expense' and is_active order by created_at limit 1;
    end if;
    if v_expense_id is null then raise exception 'Expense account is missing'; end if;
    v_tx_type:='expense';v_lines:=jsonb_build_array(jsonb_build_object('account_id',v_expense_id,'debit',p_amount,'credit',0),jsonb_build_object('account_id',case when v_account_type='expense' then v_cash_id else p_account_id end,'debit',0,'credit',p_amount));
  elsif p_entry_type='PERSONAL_CONTRIBUTION' and v_account_type='personal' then
    v_tx_type:='contribution';v_lines:=jsonb_build_array(jsonb_build_object('account_id',v_cash_id,'debit',p_amount,'credit',0),jsonb_build_object('account_id',p_account_id,'debit',0,'credit',p_amount));
  elsif p_entry_type='PERSONAL_WITHDRAWAL' and v_account_type='personal' then
    v_tx_type:='withdrawal';v_lines:=jsonb_build_array(jsonb_build_object('account_id',p_account_id,'debit',p_amount,'credit',0),jsonb_build_object('account_id',v_cash_id,'debit',0,'credit',p_amount));
  elsif p_entry_type='OPENING_BALANCE' and v_account_type not in ('income','expense') then
    v_tx_type:='opening_balance';
    if v_account_type='personal' then v_lines:=jsonb_build_array(jsonb_build_object('account_id',v_cash_id,'debit',p_amount,'credit',0),jsonb_build_object('account_id',p_account_id,'debit',0,'credit',p_amount));
    else v_lines:=jsonb_build_array(jsonb_build_object('account_id',p_account_id,'debit',p_amount,'credit',0),jsonb_build_object('account_id',v_cash_id,'debit',0,'credit',p_amount)); end if;
  else raise exception 'Entry type does not match the selected account'; end if;
  return public.live_net_post_financial_transaction(v_network_id,v_tx_type,p_description,p_idempotency_key,v_lines,null,now());
end; $ln_account_entry$;

create or replace function public.live_net_post_account_transfer(
  p_source_account_id uuid,p_destination_account_id uuid,p_amount numeric,p_description text,p_idempotency_key text
) returns uuid language plpgsql security definer set search_path = '' as $ln_account_transfer$
declare v_network_id uuid;v_source_network uuid;v_destination_network uuid;v_source_type text;v_destination_type text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select network_id,account_type into v_source_network,v_source_type from public.financial_accounts where id=p_source_account_id and is_active;
  select network_id,account_type into v_destination_network,v_destination_type from public.financial_accounts where id=p_destination_account_id and is_active;
  if v_source_network is null or v_destination_network is null or v_source_network<>v_destination_network then raise exception 'Both active accounts must belong to the same network'; end if;
  v_network_id:=v_source_network;
  if not public.live_net_is_member(v_network_id) then raise exception 'Active network membership required'; end if;
  if p_source_account_id=p_destination_account_id or p_amount is null or p_amount<=0 then raise exception 'Invalid transfer details'; end if;
  return public.live_net_post_financial_transaction(v_network_id,'transfer',p_description,p_idempotency_key,
    jsonb_build_array(
      jsonb_build_object('account_id',p_destination_account_id,
        'debit',case when v_destination_type in ('income','personal') then 0 else p_amount end,
        'credit',case when v_destination_type in ('income','personal') then p_amount else 0 end),
      jsonb_build_object('account_id',p_source_account_id,
        'debit',case when v_source_type in ('income','personal') then p_amount else 0 end,
        'credit',case when v_source_type in ('income','personal') then 0 else p_amount end)
    ),null,now());
end; $ln_account_transfer$;

create or replace function public.live_net_reverse_financial_transaction(p_transaction_id uuid,p_reason text)
returns uuid language plpgsql security definer set search_path = '' as $ln_reverse_tx$
declare v_tx public.financial_transactions%rowtype;v_lines jsonb;v_existing uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select * into v_tx from public.financial_transactions where id=p_transaction_id;
  if not found then raise exception 'Financial transaction not found'; end if;
  if not public.live_net_is_admin(v_tx.network_id) then raise exception 'Network administrator permission required'; end if;
  if p_reason is null or length(trim(p_reason))<2 then raise exception 'A reversal reason is required'; end if;
  select id into v_existing from public.financial_transactions where network_id=v_tx.network_id and reference='reversal:'||p_transaction_id::text;
  if v_existing is not null then return v_existing; end if;
  select jsonb_agg(jsonb_build_object('account_id',account_id,'debit',credit_amount,'credit',debit_amount)) into v_lines
    from public.financial_postings where transaction_id=p_transaction_id;
  return public.live_net_post_financial_transaction(v_tx.network_id,'adjustment','Reversal: '||trim(p_reason),
    'reversal:'||p_transaction_id::text,v_lines,'reversal:'||p_transaction_id::text,now());
end; $ln_reverse_tx$;

revoke all on function public.live_net_post_account_entry(uuid,text,numeric,text,text) from public,anon;
revoke all on function public.live_net_post_account_transfer(uuid,uuid,numeric,text,text) from public,anon;
revoke all on function public.live_net_reverse_financial_transaction(uuid,text) from public,anon;
grant execute on function public.live_net_post_account_entry(uuid,text,numeric,text,text) to authenticated;
grant execute on function public.live_net_post_account_transfer(uuid,uuid,numeric,text,text) to authenticated;
grant execute on function public.live_net_reverse_financial_transaction(uuid,text) to authenticated;

revoke all on function public.live_net_deliver_cards_to_store(uuid,uuid,integer,text) from public,anon;
revoke all on function public.live_net_sell_store_cards(uuid,uuid,integer,numeric,text,text) from public,anon;
grant execute on function public.live_net_deliver_cards_to_store(uuid,uuid,integer,text) to authenticated;
grant execute on function public.live_net_sell_store_cards(uuid,uuid,integer,numeric,text,text) to authenticated;

commit;

-- ============================================================
-- supabase/fresh_start/011_store_payments.sql
-- ============================================================
-- LIVE NET fresh schema: store payment receipt submission and administrator review.
-- Depends on 001 through 010.
begin;

create table if not exists public.store_payment_submissions (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  store_id uuid not null,
  receipt_number text not null check(length(trim(receipt_number)) between 2 and 120),
  amount numeric(18,2) not null check(amount>0),
  payment_method text not null check(payment_method in ('CASH','BANK_TRANSFER')),
  status text not null default 'pending' check(status in ('pending','confirmed','rejected')),
  note text, transfer_reference text,
  idempotency_key text not null,
  created_by uuid not null references public.profiles(id),
  reviewed_by uuid references public.profiles(id), reviewed_at timestamptz, review_note text,
  financial_account_id uuid,
  financial_transaction_id uuid,
  created_at timestamptz not null default now(),
  foreign key(store_id,network_id) references public.stores(id,network_id),
  foreign key(financial_account_id,network_id) references public.financial_accounts(id,network_id),
  foreign key(financial_transaction_id,network_id) references public.financial_transactions(id,network_id),
  unique(network_id,idempotency_key)
);
create index if not exists store_payment_submissions_network_idx on public.store_payment_submissions(network_id,status,created_at desc);
create index if not exists store_payment_submissions_store_idx on public.store_payment_submissions(store_id,created_at desc);
alter table public.store_payment_submissions enable row level security;
create policy store_payment_submissions_read_member on public.store_payment_submissions for select to authenticated using(public.live_net_can_access_operations(network_id));
grant select on public.store_payment_submissions to authenticated;

create or replace function public.live_net_submit_store_payment(
  p_store_id uuid,p_receipt_number text,p_amount numeric,p_payment_method text,
  p_transfer_reference text,p_note text,p_idempotency_key text
) returns uuid language plpgsql security definer set search_path = '' as $ln_submit_store_payment$
declare v_network_id uuid;v_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select network_id into v_network_id from public.stores where id=p_store_id and status='active';
  if v_network_id is null then raise exception 'Active store not found'; end if;
  if not public.live_net_is_member(v_network_id) then raise exception 'Active network membership required'; end if;
  if not exists(select 1 from public.store_memberships where store_id=p_store_id and user_id=auth.uid() and status='active' and role in ('manager','operator')) then raise exception 'Store membership required'; end if;
  if p_receipt_number is null or length(trim(p_receipt_number))<2 or p_amount is null or p_amount<=0 then raise exception 'Invalid receipt details'; end if;
  if p_payment_method not in ('CASH','BANK_TRANSFER') then raise exception 'Unsupported payment method'; end if;
  if p_payment_method='BANK_TRANSFER' and nullif(trim(p_transfer_reference),'') is null then raise exception 'Bank transfer reference is required'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid idempotency key'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_network_id::text||':'||p_idempotency_key,0));
  select id into v_id from public.store_payment_submissions where network_id=v_network_id and idempotency_key=p_idempotency_key;
  if v_id is not null then
    if not exists(select 1 from public.store_payment_submissions where id=v_id and store_id=p_store_id and receipt_number=trim(p_receipt_number) and amount=p_amount and payment_method=p_payment_method and transfer_reference is not distinct from nullif(trim(p_transfer_reference),'')) then raise exception 'Payment request key reused with different details'; end if;
    return v_id;
  end if;
  insert into public.store_payment_submissions(network_id,store_id,receipt_number,amount,payment_method,transfer_reference,note,idempotency_key,created_by)
    values(v_network_id,p_store_id,trim(p_receipt_number),p_amount,p_payment_method,nullif(trim(p_transfer_reference),''),nullif(trim(p_note),''),p_idempotency_key,auth.uid()) returning id into v_id;
  return v_id;
end; $ln_submit_store_payment$;

create or replace function public.live_net_review_store_payment(
  p_receipt_id uuid,p_confirm boolean,p_financial_account_id uuid default null,p_review_note text default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_review_store_payment$
declare v_row public.store_payment_submissions%rowtype;v_income_id uuid;v_tx_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select * into v_row from public.store_payment_submissions where id=p_receipt_id for update;
  if not found then raise exception 'Payment receipt not found'; end if;
  if not public.live_net_is_admin(v_row.network_id) then raise exception 'Network administrator permission required'; end if;
  if v_row.status<>'pending' then raise exception 'Only pending receipts can be reviewed'; end if;
  if p_confirm then
    if p_financial_account_id is null or not exists(select 1 from public.financial_accounts where id=p_financial_account_id and network_id=v_row.network_id and is_active and account_type in ('network','operational')) then raise exception 'Select a valid receiving financial account'; end if;
    select id into v_income_id from public.financial_accounts where network_id=v_row.network_id and account_type='income' and is_active order by created_at limit 1;
    if v_income_id is null then raise exception 'Income account is missing'; end if;
    v_tx_id:=public.live_net_post_financial_transaction(v_row.network_id,'income','Store payment receipt '||v_row.receipt_number,
      'store-payment:'||md5(v_row.id::text),jsonb_build_array(jsonb_build_object('account_id',p_financial_account_id,'debit',v_row.amount,'credit',0),jsonb_build_object('account_id',v_income_id,'debit',0,'credit',v_row.amount)),v_row.receipt_number,now());
  end if;
  update public.store_payment_submissions set status=case when p_confirm then 'confirmed' else 'rejected' end,
    financial_account_id=case when p_confirm then p_financial_account_id else null end,financial_transaction_id=v_tx_id,
    reviewed_by=auth.uid(),reviewed_at=now(),review_note=nullif(trim(p_review_note),'') where id=p_receipt_id;
  return p_receipt_id;
end; $ln_review_store_payment$;

revoke all on function public.live_net_submit_store_payment(uuid,text,numeric,text,text,text,text) from public,anon;
revoke all on function public.live_net_review_store_payment(uuid,boolean,uuid,text) from public,anon;
grant execute on function public.live_net_submit_store_payment(uuid,text,numeric,text,text,text,text) to authenticated;
grant execute on function public.live_net_review_store_payment(uuid,boolean,uuid,text) to authenticated;

commit;

-- ============================================================
-- supabase/fresh_start/012_realtime_publication.sql
-- ============================================================
-- LIVE NET: publish network-scoped business tables for authenticated Postgres Changes subscriptions.
-- Depends on 001 through 011. RLS remains the authorization boundary.
begin;

do $ln_realtime_publication$
declare
  v_table text;
  v_tables text[] := array[
    'network_memberships',
    'stores',
    'financial_accounts',
    'financial_transactions',
    'financial_postings',
    'inventory_items',
    'stock_movements',
    'card_products',
    'card_batches',
    'card_inventory_movements',
    'card_sales',
    'payment_receipts',
    'maintenance_allocations',
    'sync_events',
    'store_access_requests',
    'store_orders',
    'card_store_movements',
    'store_payment_submissions'
  ];
begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime') then
    foreach v_table in array v_tables loop
      if to_regclass('public.'||v_table) is not null
         and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename=v_table) then
        execute format('alter publication supabase_realtime add table public.%I',v_table);
      end if;
    end loop;
  end if;
end; $ln_realtime_publication$;

commit;
