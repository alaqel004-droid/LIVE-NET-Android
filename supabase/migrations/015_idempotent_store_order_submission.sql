-- LIVE NET migration 015: idempotent store-order submission.
-- Apply after migrations 001-014 on the NEW Supabase project only.
begin;

alter table public.orders
  add column if not exists client_request_id uuid;

create unique index if not exists orders_network_client_request_uidx
  on public.orders(network_id, client_request_id)
  where client_request_id is not null;

create or replace function public.submit_store_order_idempotent(
  p_store_id uuid,
  p_client_request_id uuid,
  p_item_description text,
  p_quantity integer,
  p_total_minor bigint default 0
)
returns public.orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network_id uuid;
  v_result public.orders;
  v_user_id uuid := (select auth.uid());
begin
  if v_user_id is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_client_request_id is null then raise exception 'CLIENT_REQUEST_ID_REQUIRED'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'INVALID_QUANTITY'; end if;
  if p_total_minor is null or p_total_minor < 0 then raise exception 'INVALID_TOTAL'; end if;
  if length(trim(coalesce(p_item_description,''))) < 1 then
    raise exception 'ITEM_DESCRIPTION_REQUIRED';
  end if;

  select s.network_id into v_network_id
  from public.stores s
  where s.id = p_store_id and s.is_active and s.archived_at is null;

  if v_network_id is null then raise exception 'STORE_NOT_AVAILABLE'; end if;
  if not public.is_store_member(p_store_id) then raise exception 'NOT_AUTHORIZED'; end if;

  insert into public.orders(
    network_id, store_id, created_by, item_description, quantity,
    total_minor, client_request_id
  ) values (
    v_network_id, p_store_id, v_user_id, trim(p_item_description),
    p_quantity, p_total_minor, p_client_request_id
  )
  on conflict (network_id, client_request_id)
    where client_request_id is not null
  do nothing
  returning * into v_result;

  if not found then
    select * into v_result
    from public.orders
    where network_id = v_network_id
      and client_request_id = p_client_request_id
    for update;

    if not found then raise exception 'ORDER_RETRY_LOOKUP_FAILED'; end if;

    if v_result.store_id <> p_store_id
       or v_result.created_by <> v_user_id
       or v_result.item_description <> trim(p_item_description)
       or v_result.quantity <> p_quantity
       or v_result.total_minor <> p_total_minor then
      raise exception 'CLIENT_REQUEST_ID_CONFLICT';
    end if;

    return v_result;
  end if;

  insert into public.audit_log(
    network_id, actor_user_id, action, entity_type, entity_id, details
  ) values (
    v_network_id, v_user_id, 'ORDER_SUBMITTED', 'order', v_result.id,
    jsonb_build_object(
      'quantity', p_quantity,
      'total_minor', p_total_minor,
      'client_request_id', p_client_request_id
    )
  );

  return v_result;
end;
$$;

revoke all on function public.submit_store_order_idempotent(uuid,uuid,text,integer,bigint)
  from public, anon;
grant execute on function public.submit_store_order_idempotent(uuid,uuid,text,integer,bigint)
  to authenticated;

commit;
