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
