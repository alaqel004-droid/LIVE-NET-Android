-- LIVE NET fresh database: configurable maintenance and development allocation
-- Depends on 001_core_foundation.sql and 003_financial_ledger.sql.
begin;

alter table public.financial_accounts drop constraint if exists financial_accounts_account_type_check;
alter table public.financial_accounts add constraint financial_accounts_account_type_check
  check (account_type in ('network','maintenance','personal','operational','income','expense'));

-- Final bootstrap definition includes the complete standard account set.
create or replace function public.live_net_create_network(p_name text, p_currency_code text default 'SAR')
returns uuid language plpgsql security definer set search_path = '' as $
declare v_network_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_name is null or length(trim(p_name)) not between 2 and 120 then raise exception 'Invalid network name'; end if;
  if p_currency_code is null or p_currency_code !~ '^[A-Z]{3} (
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
  idempotency_key text not null,
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  check (period_start is null or period_end is null or period_end >= period_start),
  unique (network_id, idempotency_key)
);

create or replace function public.live_net_allocate_maintenance_fund(
  p_network_id uuid, p_source_account_id uuid, p_maintenance_account_id uuid,
  p_profit_base numeric, p_idempotency_key text,
  p_period_start date default null, p_period_end date default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_percent numeric(5,2);
  v_amount numeric(18,2);
  v_tx_id uuid;
  v_existing uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then
    raise exception 'Network administrator permission required';
  end if;
  if p_profit_base is null or p_profit_base <= 0 then raise exception 'Profit base must be positive'; end if;
  select maintenance_allocation_percent into v_percent from public.network_settings where network_id = p_network_id;
  if v_percent is null then raise exception 'Maintenance allocation percentage has not been configured'; end if;
  if p_source_account_id = p_maintenance_account_id then raise exception 'Source and maintenance accounts must differ'; end if;
  if not exists (select 1 from public.financial_accounts where id = p_source_account_id and network_id = p_network_id and is_active
      and account_type in ('network','operational')) then raise exception 'Invalid source account'; end if;
  if not exists (select 1 from public.financial_accounts where id = p_maintenance_account_id and network_id = p_network_id and is_active
      and account_type = 'maintenance') then raise exception 'Invalid maintenance account'; end if;
  v_amount := round(p_profit_base * v_percent / 100, 2);
  if v_amount <= 0 then raise exception 'Calculated allocation is zero'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_network_id::text || ':' || p_idempotency_key,0));
  select financial_transaction_id into v_existing from public.maintenance_allocations
    where network_id = p_network_id and idempotency_key = p_idempotency_key;
  if v_existing is not null then return v_existing; end if;
  insert into public.financial_transactions(network_id, transaction_type, description, reference, idempotency_key, created_by)
  values (p_network_id, 'maintenance_allocation', 'Allocation to maintenance and development fund',
    coalesce(p_period_start::text || ' - ' || p_period_end::text, 'Profit allocation'),
    'maintenance:' || p_idempotency_key, auth.uid()) returning id into v_tx_id;
  insert into public.financial_postings(network_id, transaction_id, account_id, debit_amount, credit_amount)
  values (p_network_id, v_tx_id, p_source_account_id, v_amount, 0),
         (p_network_id, v_tx_id, p_maintenance_account_id, 0, v_amount);
  insert into public.maintenance_allocations(network_id, source_account_id, maintenance_account_id,
    profit_base, allocation_percent, allocated_amount, period_start, period_end, financial_transaction_id, idempotency_key, created_by)
  values (p_network_id, p_source_account_id, p_maintenance_account_id, p_profit_base, v_percent,
    v_amount, p_period_start, p_period_end, v_tx_id, p_idempotency_key, auth.uid());
  return v_tx_id;
end; $$;

alter table public.maintenance_allocations enable row level security;
create policy maintenance_allocations_read_member on public.maintenance_allocations
  for select to authenticated using (public.live_net_is_member(network_id));
revoke all on function public.live_net_allocate_maintenance_fund(uuid,uuid,uuid,numeric,text,date,date) from public, anon;
grant execute on function public.live_net_allocate_maintenance_fund(uuid,uuid,uuid,numeric,text,date,date) to authenticated;
grant select on public.maintenance_allocations to authenticated;

commit;
 then raise exception 'Invalid currency code'; end if;
  insert into public.networks(name, currency_code, created_by)
    values (trim(p_name), p_currency_code) returning id into v_network_id;
  insert into public.network_memberships(network_id, user_id, role, status)
    values (v_network_id, auth.uid(), 'owner', 'active');
  insert into public.network_settings(network_id) values (v_network_id);
  insert into public.financial_accounts(network_id, account_type, name)
    values (v_network_id, 'network', 'الحساب العام'),
           (v_network_id, 'maintenance', 'حساب صيانة وتطوير الشبكة'),
           (v_network_id, 'income', 'إيرادات المبيعات'),
           (v_network_id, 'expense', 'مصروفات الشبكة');
  return v_network_id;
end; $;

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
  idempotency_key text not null,
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  check (period_start is null or period_end is null or period_end >= period_start),
  unique (network_id, idempotency_key)
);

create or replace function public.live_net_allocate_maintenance_fund(
  p_network_id uuid, p_source_account_id uuid, p_maintenance_account_id uuid,
  p_profit_base numeric, p_idempotency_key text,
  p_period_start date default null, p_period_end date default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_percent numeric(5,2);
  v_amount numeric(18,2);
  v_tx_id uuid;
  v_existing uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then
    raise exception 'Network administrator permission required';
  end if;
  if p_profit_base is null or p_profit_base <= 0 then raise exception 'Profit base must be positive'; end if;
  select maintenance_allocation_percent into v_percent from public.network_settings where network_id = p_network_id;
  if v_percent is null then raise exception 'Maintenance allocation percentage has not been configured'; end if;
  if p_source_account_id = p_maintenance_account_id then raise exception 'Source and maintenance accounts must differ'; end if;
  if not exists (select 1 from public.financial_accounts where id = p_source_account_id and network_id = p_network_id and is_active
      and account_type in ('network','operational')) then raise exception 'Invalid source account'; end if;
  if not exists (select 1 from public.financial_accounts where id = p_maintenance_account_id and network_id = p_network_id and is_active
      and account_type = 'maintenance') then raise exception 'Invalid maintenance account'; end if;
  v_amount := round(p_profit_base * v_percent / 100, 2);
  if v_amount <= 0 then raise exception 'Calculated allocation is zero'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_network_id::text || ':' || p_idempotency_key,0));
  select financial_transaction_id into v_existing from public.maintenance_allocations
    where network_id = p_network_id and idempotency_key = p_idempotency_key;
  if v_existing is not null then return v_existing; end if;
  insert into public.financial_transactions(network_id, transaction_type, description, reference, idempotency_key, created_by)
  values (p_network_id, 'maintenance_allocation', 'Allocation to maintenance and development fund',
    coalesce(p_period_start::text || ' - ' || p_period_end::text, 'Profit allocation'),
    'maintenance:' || p_idempotency_key, auth.uid()) returning id into v_tx_id;
  insert into public.financial_postings(network_id, transaction_id, account_id, debit_amount, credit_amount)
  values (p_network_id, v_tx_id, p_source_account_id, v_amount, 0),
         (p_network_id, v_tx_id, p_maintenance_account_id, 0, v_amount);
  insert into public.maintenance_allocations(network_id, source_account_id, maintenance_account_id,
    profit_base, allocation_percent, allocated_amount, period_start, period_end, financial_transaction_id, idempotency_key, created_by)
  values (p_network_id, p_source_account_id, p_maintenance_account_id, p_profit_base, v_percent,
    v_amount, p_period_start, p_period_end, v_tx_id, p_idempotency_key, auth.uid());
  return v_tx_id;
end; $$;

alter table public.maintenance_allocations enable row level security;
create policy maintenance_allocations_read_member on public.maintenance_allocations
  for select to authenticated using (public.live_net_is_member(network_id));
revoke all on function public.live_net_allocate_maintenance_fund(uuid,uuid,uuid,numeric,text,date,date) from public, anon;
grant execute on function public.live_net_allocate_maintenance_fund(uuid,uuid,uuid,numeric,text,date,date) to authenticated;
grant select on public.maintenance_allocations to authenticated;

commit;
