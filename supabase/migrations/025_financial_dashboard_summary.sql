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
