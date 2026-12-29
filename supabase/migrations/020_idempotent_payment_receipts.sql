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
