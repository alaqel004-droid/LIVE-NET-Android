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
