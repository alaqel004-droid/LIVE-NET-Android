-- LIVE NET fresh schema: card stock held by stores and store-level sales.
-- Depends on 001 through 009.
begin;

create table if not exists public.card_store_movements (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  store_id uuid not null, product_id uuid not null, batch_id uuid not null,
  movement_type text not null check (movement_type in ('receipt','sale','adjustment_in','adjustment_out','return')),
  quantity integer not null check (quantity>0),
  reference_id uuid, idempotency_key text not null,
  created_by uuid not null references public.profiles(id), created_at timestamptz not null default now(),
  foreign key(store_id,network_id) references public.stores(id,network_id),
  foreign key(product_id,network_id) references public.card_products(id,network_id),
  foreign key(batch_id,network_id) references public.card_batches(id,network_id),
  unique(network_id,idempotency_key)
);
create index if not exists card_store_movements_store_idx on public.card_store_movements(store_id,product_id,created_at desc);

create or replace view public.card_store_balances with (security_invoker=true) as
select m.network_id,m.store_id,m.product_id,
  coalesce(sum(case when m.movement_type in ('receipt','adjustment_in','return') then m.quantity
                    when m.movement_type in ('sale','adjustment_out') then -m.quantity end),0)::bigint as quantity_available
from public.card_store_movements m group by m.network_id,m.store_id,m.product_id;

alter table public.card_store_movements enable row level security;
create policy card_store_movements_read_member on public.card_store_movements for select to authenticated using(public.live_net_is_member(network_id));
grant select on public.card_store_movements,public.card_store_balances to authenticated;

create or replace function public.live_net_deliver_cards_to_store(
  p_batch_id uuid,p_store_id uuid,p_quantity integer,p_idempotency_key text
) returns uuid language plpgsql security definer set search_path = '' as $ln_deliver_cards$
declare v_network_id uuid; v_product_id uuid; v_batch_balance bigint; v_id uuid; v_role text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select network_id,product_id into v_network_id,v_product_id from public.card_batches where id=p_batch_id for update;
  if v_network_id is null then raise exception 'Card batch not found'; end if;
  if not public.live_net_is_admin(v_network_id) then raise exception 'Network administrator permission required'; end if;
  if not exists(select 1 from public.stores where id=p_store_id and network_id=v_network_id and status='active') then raise exception 'Active store not found'; end if;
  if p_quantity is null or p_quantity<=0 or p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid delivery details'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_network_id::text||':'||p_idempotency_key,0));
  select id into v_id from public.card_store_movements where network_id=v_network_id and idempotency_key=p_idempotency_key;
  if v_id is not null then
    if not exists(select 1 from public.card_store_movements where id=v_id and batch_id=p_batch_id and store_id=p_store_id and product_id=v_product_id and quantity=p_quantity and movement_type='receipt') then raise exception 'Delivery key reused with different details'; end if;
    return v_id;
  end if;
  select quantity_on_hand into v_batch_balance from public.card_batch_balances where batch_id=p_batch_id;
  if coalesce(v_batch_balance,0)<p_quantity then raise exception 'Insufficient central card stock'; end if;
  insert into public.card_inventory_movements(network_id,batch_id,movement_type,quantity,reference_type,reference_id,idempotency_key,created_by)
    values(v_network_id,p_batch_id,'sale',p_quantity,'store_delivery',p_store_id,'store-delivery:'||md5(p_idempotency_key),auth.uid());
  insert into public.card_store_movements(network_id,store_id,product_id,batch_id,movement_type,quantity,idempotency_key,created_by)
    values(v_network_id,p_store_id,v_product_id,p_batch_id,'receipt',p_quantity,p_idempotency_key,auth.uid()) returning id into v_id;
  return v_id;
end; $ln_deliver_cards$;

create or replace function public.live_net_sell_store_cards(
  p_store_id uuid,p_product_id uuid,p_quantity integer,p_unit_price numeric,p_idempotency_key text,p_customer_reference text default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_sell_store_cards$
declare v_network_id uuid; v_role text; v_available bigint; v_sale_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select network_id into v_network_id from public.stores where id=p_store_id and status='active';
  if v_network_id is null then raise exception 'Active store not found'; end if;
  select role into v_role from public.network_memberships where network_id=v_network_id and user_id=auth.uid() and status='active';
  if v_role not in ('owner','admin','operator') or v_role is null then raise exception 'Role cannot sell cards'; end if;
  if v_role='operator' and not exists(select 1 from public.store_memberships where store_id=p_store_id and user_id=auth.uid() and status='active' and role in ('manager','operator')) then raise exception 'Operator is not assigned to this store'; end if;
  if p_quantity is null or p_quantity<=0 or p_unit_price is null or p_unit_price<0 or p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid card sale details'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_network_id::text||':'||p_store_id::text||':'||p_product_id::text,0));
  select quantity_available into v_available from public.card_store_balances where store_id=p_store_id and product_id=p_product_id;
  if coalesce(v_available,0)<p_quantity then raise exception 'Insufficient store card stock'; end if;
  insert into public.card_sales(network_id,store_id,product_id,quantity,unit_price,idempotency_key,customer_reference,sold_by)
    values(v_network_id,p_store_id,p_product_id,p_quantity,p_unit_price,p_idempotency_key,nullif(trim(p_customer_reference),''),auth.uid())
    on conflict(network_id,idempotency_key) do nothing returning id into v_sale_id;
  if v_sale_id is null then
    select id into v_sale_id from public.card_sales where network_id=v_network_id and idempotency_key=p_idempotency_key
      and store_id=p_store_id and product_id=p_product_id and quantity=p_quantity and unit_price=p_unit_price;
    if v_sale_id is null then raise exception 'Sale key reused with different details'; end if;
    return v_sale_id;
  end if;
  insert into public.card_store_movements(network_id,store_id,product_id,batch_id,movement_type,quantity,reference_id,idempotency_key,created_by)
  select v_network_id,p_store_id,p_product_id,x.batch_id,'sale',x.take,v_sale_id,
    'store-sale:'||md5(p_idempotency_key||':'||x.batch_id::text),auth.uid()
  from (
    select b.batch_id, least(b.quantity_on_hand,
      greatest(0,p_quantity-coalesce(sum(b.quantity_on_hand) over(order by b.received_at,b.batch_id rows between unbounded preceding and 1 preceding),0)))::integer as take
    from (select m.batch_id,cb.received_at,coalesce(sum(case when m.movement_type in ('receipt','adjustment_in','return') then m.quantity else -m.quantity end),0)::bigint as quantity_on_hand
      from public.card_store_movements m join public.card_batches cb on cb.id=m.batch_id
      where m.store_id=p_store_id and m.product_id=p_product_id group by m.batch_id,cb.received_at
      having coalesce(sum(case when m.movement_type in ('receipt','adjustment_in','return') then m.quantity else -m.quantity end),0)>0) b
  ) x where x.take>0;
  return v_sale_id;
end; $ln_sell_store_cards$;

revoke all on function public.live_net_deliver_cards_to_store(uuid,uuid,integer,text) from public,anon;
revoke all on function public.live_net_sell_store_cards(uuid,uuid,integer,numeric,text,text) from public,anon;
grant execute on function public.live_net_deliver_cards_to_store(uuid,uuid,integer,text) to authenticated;
grant execute on function public.live_net_sell_store_cards(uuid,uuid,integer,numeric,text,text) to authenticated;

commit;