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
