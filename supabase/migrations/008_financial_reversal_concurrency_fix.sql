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
