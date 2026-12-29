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
