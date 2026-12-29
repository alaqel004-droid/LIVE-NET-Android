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
