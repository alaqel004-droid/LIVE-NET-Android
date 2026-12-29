-- LIVE NET migration 021: idempotent card delivery and store sale posting.
begin;

alter table public.card_inventory_movements
  add column if not exists client_delivery_id uuid;
alter table public.card_sales
  add column if not exists client_sale_id uuid;

create unique index if not exists card_delivery_client_id_uidx
on public.card_inventory_movements(network_id,client_delivery_id)
where movement_type = 'DELIVERY' and client_delivery_id is not null;

create unique index if not exists card_sale_client_id_uidx
on public.card_sales(store_id,client_sale_id)
where client_sale_id is not null;

create or replace function public.deliver_cards_to_store_idempotent(
  p_batch_id uuid,
  p_store_id uuid,
  p_quantity integer,
  p_note text,
  p_client_delivery_id uuid
)
returns public.card_inventory_movements
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network_id uuid;
  v_batch public.card_batches;
  v_existing public.card_inventory_movements;
  v_result public.card_inventory_movements;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'INVALID_QUANTITY'; end if;
  if p_client_delivery_id is null then raise exception 'CLIENT_DELIVERY_ID_REQUIRED'; end if;

  select network_id into v_network_id from public.card_batches where id = p_batch_id;
  if not found then raise exception 'BATCH_NOT_FOUND'; end if;
  if not public.is_network_admin(v_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if not exists (select 1 from public.networks where id = v_network_id and is_active) then
    raise exception 'NETWORK_NOT_ACTIVE';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_network_id::text || ':' || p_client_delivery_id::text, 0)
  );

  select * into v_existing
  from public.card_inventory_movements
  where network_id = v_network_id
    and movement_type = 'DELIVERY'
    and client_delivery_id = p_client_delivery_id;
  if found then
    if v_existing.created_by <> (select auth.uid())
       or v_existing.batch_id <> p_batch_id
       or v_existing.store_id <> p_store_id
       or v_existing.quantity_delta <> p_quantity
       or v_existing.note <> trim(coalesce(p_note,'')) then
      raise exception 'CLIENT_DELIVERY_ID_CONFLICT';
    end if;
    return v_existing;
  end if;

  select * into v_batch from public.card_batches where id = p_batch_id for update;
  if not found then raise exception 'BATCH_NOT_FOUND'; end if;
  if v_batch.quantity_remaining < p_quantity then raise exception 'INSUFFICIENT_BATCH_STOCK'; end if;

  if not exists (
    select 1 from public.stores s
    where s.id = p_store_id and s.network_id = v_network_id
      and s.is_active and s.archived_at is null
  ) then raise exception 'STORE_NOT_AVAILABLE'; end if;

  update public.card_batches
  set quantity_remaining = quantity_remaining - p_quantity
  where id = p_batch_id;

  insert into public.store_card_inventory(network_id,store_id,product_id,quantity_available,updated_at)
  values (v_network_id,p_store_id,v_batch.product_id,p_quantity,now())
  on conflict (store_id,product_id)
  do update set quantity_available = public.store_card_inventory.quantity_available + excluded.quantity_available,
                updated_at = now();

  insert into public.card_inventory_movements(
    network_id,store_id,product_id,batch_id,movement_type,quantity_delta,note,created_by,client_delivery_id
  ) values (
    v_network_id,p_store_id,v_batch.product_id,p_batch_id,'DELIVERY',p_quantity,
    trim(coalesce(p_note,'')),(select auth.uid()),p_client_delivery_id
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_network_id,(select auth.uid()),'CARDS_DELIVERED','card_inventory',v_result.id,
          jsonb_build_object('store_id',p_store_id,'product_id',v_batch.product_id,
            'quantity',p_quantity,'client_delivery_id',p_client_delivery_id));
  return v_result;
end;
$$;

create or replace function public.record_store_card_sale_idempotent(
  p_store_id uuid,
  p_product_id uuid,
  p_quantity integer,
  p_unit_price_minor bigint,
  p_client_sale_id uuid
)
returns public.card_sales
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network_id uuid;
  v_balance integer;
  v_existing public.card_sales;
  v_result public.card_sales;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'INVALID_QUANTITY'; end if;
  if p_unit_price_minor is null or p_unit_price_minor < 0 then raise exception 'INVALID_PRICE'; end if;
  if p_client_sale_id is null then raise exception 'CLIENT_SALE_ID_REQUIRED'; end if;
  if not public.is_store_member(p_store_id) then raise exception 'NOT_AUTHORIZED'; end if;

  select s.network_id into v_network_id
  from public.stores s
  join public.networks n on n.id = s.network_id and n.is_active
  where s.id = p_store_id and s.is_active and s.archived_at is null;
  if v_network_id is null then raise exception 'STORE_NOT_AVAILABLE'; end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_store_id::text || ':' || p_client_sale_id::text, 0)
  );

  select * into v_existing
  from public.card_sales
  where store_id = p_store_id and client_sale_id = p_client_sale_id;
  if found then
    if v_existing.created_by <> (select auth.uid())
       or v_existing.product_id <> p_product_id
       or v_existing.quantity <> p_quantity
       or v_existing.unit_price_minor <> p_unit_price_minor then
      raise exception 'CLIENT_SALE_ID_CONFLICT';
    end if;
    return v_existing;
  end if;

  if not exists (
    select 1 from public.card_products p
    where p.id = p_product_id and p.network_id = v_network_id and p.is_active
  ) then raise exception 'PRODUCT_NOT_AVAILABLE'; end if;

  select i.quantity_available into v_balance
  from public.store_card_inventory i
  where i.store_id = p_store_id and i.product_id = p_product_id
  for update;
  if not found or v_balance < p_quantity then raise exception 'INSUFFICIENT_STORE_STOCK'; end if;

  update public.store_card_inventory
  set quantity_available = quantity_available - p_quantity, updated_at = now()
  where store_id = p_store_id and product_id = p_product_id;

  insert into public.card_sales(
    network_id,store_id,product_id,quantity,unit_price_minor,created_by,client_sale_id
  ) values (
    v_network_id,p_store_id,p_product_id,p_quantity,p_unit_price_minor,(select auth.uid()),p_client_sale_id
  ) returning * into v_result;

  insert into public.card_inventory_movements(
    network_id,store_id,product_id,movement_type,quantity_delta,reference_id,note,created_by
  ) values (
    v_network_id,p_store_id,p_product_id,'SALE',-p_quantity,v_result.id,
    'Store card sale',(select auth.uid())
  );

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_network_id,(select auth.uid()),'STORE_CARD_SALE_RECORDED','card_sale',v_result.id,
          jsonb_build_object('store_id',p_store_id,'product_id',p_product_id,
            'quantity',p_quantity,'total_minor',v_result.total_minor,'client_sale_id',p_client_sale_id));

  return v_result;
end;
$$;

revoke execute on function public.deliver_cards_to_store_idempotent(uuid,uuid,integer,text,uuid) from public, anon;
revoke execute on function public.record_store_card_sale_idempotent(uuid,uuid,integer,bigint,uuid) from public, anon;
grant execute on function public.deliver_cards_to_store_idempotent(uuid,uuid,integer,text,uuid) to authenticated;
grant execute on function public.record_store_card_sale_idempotent(uuid,uuid,integer,bigint,uuid) to authenticated;

commit;
