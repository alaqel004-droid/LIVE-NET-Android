-- LIVE NET fresh database: inventory ledger
-- Depends only on supabase/fresh_start/001_core_foundation.sql.
begin;

create table if not exists public.inventory_items (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  sku text,
  name text not null check (length(trim(name)) between 1 and 160),
  unit text not null default 'piece' check (length(trim(unit)) between 1 and 24),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (network_id, id)
);
create unique index if not exists inventory_items_network_sku_uq
  on public.inventory_items(network_id, lower(sku)) where sku is not null;

create unique index if not exists stores_id_network_uq on public.stores(id, network_id);

create table if not exists public.stock_movements (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  store_id uuid not null,
  item_id uuid not null,
  movement_type text not null check (movement_type in ('opening','receipt','issue','adjustment_in','adjustment_out')),
  quantity numeric(14,3) not null check (quantity > 0),
  occurred_at timestamptz not null default now(),
  reference text,
  notes text,
  idempotency_key text not null check (length(trim(idempotency_key)) between 8 and 160),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  foreign key (store_id, network_id) references public.stores(id, network_id),
  foreign key (item_id, network_id) references public.inventory_items(id, network_id),
  unique (network_id, idempotency_key)
);
create index if not exists stock_movements_store_item_time_idx
  on public.stock_movements(store_id, item_id, occurred_at, created_at);

create or replace view public.stock_balances with (security_invoker = true) as
select
  m.network_id, m.store_id, m.item_id,
  coalesce(sum(case when m.movement_type in ('opening','receipt','adjustment_in') then m.quantity
                    when m.movement_type in ('issue','adjustment_out') then -m.quantity end), 0)::numeric(14,3) as quantity_on_hand
from public.stock_movements m
group by m.network_id, m.store_id, m.item_id;

create or replace function public.live_net_post_stock_movement(
  p_store_id uuid, p_item_id uuid, p_movement_type text, p_quantity numeric,
  p_idempotency_key text, p_reference text default null, p_notes text default null,
  p_occurred_at timestamptz default now()
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_network_id uuid;
  v_movement_id uuid;
  v_current numeric(14,3);
  v_delta numeric(14,3);
  v_role text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'Quantity must be greater than zero'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid idempotency key'; end if;
  if p_movement_type not in ('opening','receipt','issue','adjustment_in','adjustment_out') then
    raise exception 'Unsupported stock movement type';
  end if;
  select s.network_id into v_network_id from public.stores s
    where s.id = p_store_id and s.status = 'active';
  if v_network_id is null then raise exception 'Store not found or inactive'; end if;
  if not exists (select 1 from public.inventory_items i
      where i.id = p_item_id and i.network_id = v_network_id and i.is_active) then
    raise exception 'Inventory item not found or inactive';
  end if;
  select m.role into v_role from public.network_memberships m
    where m.network_id = v_network_id and m.user_id = auth.uid() and m.status = 'active';
  if v_role is null then raise exception 'Active network membership required'; end if;
  if v_role not in ('owner','admin','operator') then raise exception 'Role cannot post stock movements'; end if;
  if v_role = 'operator' and not exists (
    select 1 from public.store_memberships sm where sm.store_id = p_store_id
      and sm.user_id = auth.uid() and sm.status = 'active' and sm.role in ('manager','operator')
  ) then raise exception 'Operator is not assigned to this store'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_store_id::text || ':' || p_item_id::text, 0));
  select id into v_movement_id from public.stock_movements
    where network_id = v_network_id and idempotency_key = p_idempotency_key;
  if v_movement_id is not null then
    if not exists (select 1 from public.stock_movements where id = v_movement_id
      and store_id = p_store_id and item_id = p_item_id and movement_type = p_movement_type
      and quantity = p_quantity and reference is not distinct from p_reference
      and notes is not distinct from p_notes) then
      raise exception 'Stock movement idempotency key was reused with different details';
    end if;
    return v_movement_id;
  end if;
  select coalesce(sum(case when movement_type in ('opening','receipt','adjustment_in') then quantity
                           else -quantity end), 0)
    into v_current from public.stock_movements
    where store_id = p_store_id and item_id = p_item_id;
  v_delta := case when p_movement_type in ('opening','receipt','adjustment_in')
                  then p_quantity else -p_quantity end;
  if v_current + v_delta < 0 then raise exception 'Insufficient stock'; end if;
  if p_movement_type = 'opening' and exists (select 1 from public.stock_movements
      where store_id = p_store_id and item_id = p_item_id and movement_type = 'opening') then
    raise exception 'Opening balance already recorded for this store and item';
  end if;
  insert into public.stock_movements(network_id, store_id, item_id, movement_type, quantity,
    idempotency_key, reference, notes, occurred_at, created_by)
  values (v_network_id, p_store_id, p_item_id, p_movement_type, p_quantity,
    p_idempotency_key, p_reference, p_notes, coalesce(p_occurred_at, now()), auth.uid())
  returning id into v_movement_id;
  return v_movement_id;
end; $$;

drop trigger if exists inventory_items_touch_updated_at on public.inventory_items;
create trigger inventory_items_touch_updated_at before update on public.inventory_items
for each row execute function public.live_net_touch_updated_at();

alter table public.inventory_items enable row level security;
alter table public.stock_movements enable row level security;

create policy inventory_items_read_member on public.inventory_items
  for select to authenticated using (public.live_net_can_access_operations(network_id));
create policy stock_movements_read_member on public.stock_movements
  for select to authenticated using (public.live_net_can_access_operations(network_id));

revoke all on function public.live_net_post_stock_movement(uuid,uuid,text,numeric,text,text,text,timestamptz) from public, anon;
grant execute on function public.live_net_post_stock_movement(uuid,uuid,text,numeric,text,text,text,timestamptz) to authenticated;
grant select on public.inventory_items, public.stock_movements, public.stock_balances to authenticated;

commit;
