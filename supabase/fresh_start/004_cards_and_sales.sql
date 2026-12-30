-- LIVE NET fresh database: cards, batches, sales and receipts
-- Depends only on 001_core_foundation.sql and 003_financial_ledger.sql.
begin;

create table if not exists public.card_products (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 160),
  denomination numeric(18,2) not null check (denomination > 0),
  validity_days integer check (validity_days is null or validity_days > 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (id, network_id)
);

create table if not exists public.card_batches (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  product_id uuid not null,
  batch_code text not null,
  received_quantity integer not null check (received_quantity > 0),
  unit_cost numeric(18,2) not null default 0 check (unit_cost >= 0),
  received_at timestamptz not null default now(),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  foreign key (product_id, network_id) references public.card_products(id, network_id),
  unique (network_id, batch_code),
  unique (id, network_id)
);

create table if not exists public.card_inventory_movements (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  batch_id uuid not null,
  movement_type text not null check (movement_type in ('receipt','sale','adjustment_in','adjustment_out','return')),
  quantity integer not null check (quantity > 0),
  reference_type text,
  reference_id uuid,
  idempotency_key text not null,
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  foreign key (batch_id, network_id) references public.card_batches(id, network_id),
  unique (network_id, idempotency_key)
);
create index if not exists card_inventory_batch_idx on public.card_inventory_movements(batch_id, created_at);

create or replace view public.card_batch_balances with (security_invoker = true) as
select b.network_id, b.id as batch_id, b.product_id, b.batch_code, b.received_at,
  coalesce(sum(case when m.movement_type in ('receipt','adjustment_in','return') then m.quantity
                    when m.movement_type in ('sale','adjustment_out') then -m.quantity end),0)::bigint as quantity_on_hand
from public.card_batches b left join public.card_inventory_movements m on m.batch_id = b.id
group by b.network_id, b.id, b.product_id, b.batch_code, b.received_at;

create table if not exists public.card_sales (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  store_id uuid not null,
  product_id uuid not null,
  quantity integer not null check (quantity > 0),
  unit_price numeric(18,2) not null check (unit_price >= 0),
  total_amount numeric(18,2) generated always as (quantity * unit_price) stored,
  customer_reference text,
  status text not null default 'completed' check (status in ('completed','reversed')),
  idempotency_key text not null,
  sold_at timestamptz not null default now(),
  sold_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  foreign key (store_id, network_id) references public.stores(id, network_id),
  foreign key (product_id, network_id) references public.card_products(id, network_id),
  unique (network_id, idempotency_key),
  unique (id, network_id)
);

create table if not exists public.payment_receipts (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  sale_id uuid not null,
  account_id uuid not null references public.financial_accounts(id),
  amount numeric(18,2) not null check (amount > 0),
  payment_method text not null check (payment_method in ('cash','bank_transfer','electronic','other')),
  reference text,
  idempotency_key text not null,
  received_at timestamptz not null default now(),
  received_by uuid not null references public.profiles(id),
  foreign key (sale_id, network_id) references public.card_sales(id, network_id),
  unique (network_id, idempotency_key)
);

alter table public.payment_receipts
  add column if not exists financial_transaction_id uuid references public.financial_transactions(id);

create or replace function public.live_net_record_card_payment(
  p_network_id uuid, p_sale_id uuid, p_receiving_account_id uuid, p_income_account_id uuid,
  p_amount numeric, p_payment_method text, p_idempotency_key text, p_reference text default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_receipt$
declare
  v_receipt_id uuid;
  v_sale_total numeric(18,2);
  v_store_id uuid;
  v_role text;
  v_paid numeric(18,2);
  v_transaction_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_member(p_network_id) then
    raise exception 'Active network membership required';
  end if;
  select role into v_role from public.network_memberships where network_id = p_network_id and user_id = auth.uid() and status = 'active';
  if v_role is null or v_role not in ('owner','admin','operator') then raise exception 'Role cannot record card payments'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Payment amount must be positive'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid idempotency key'; end if;
  if p_payment_method not in ('cash','bank_transfer','electronic','other') then raise exception 'Invalid payment method'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_network_id::text || ':' || p_idempotency_key,0));
  select total_amount, store_id into v_sale_total, v_store_id from public.card_sales
    where id = p_sale_id and network_id = p_network_id and status = 'completed' for update;
  if not found then raise exception 'Completed sale not found'; end if;
  if v_role = 'operator' and not exists (select 1 from public.store_memberships
    where store_id = v_store_id and user_id = auth.uid() and status = 'active' and role in ('manager','operator')) then
    raise exception 'Operator is not assigned to this sale store';
  end if;
  select id into v_receipt_id from public.payment_receipts
    where network_id = p_network_id and idempotency_key = p_idempotency_key;
  if v_receipt_id is not null then
    if not exists (select 1 from public.payment_receipts where id = v_receipt_id
      and sale_id = p_sale_id and account_id = p_receiving_account_id and amount = p_amount
      and payment_method = p_payment_method and reference is not distinct from p_reference) then
      raise exception 'Payment idempotency key was reused with different details';
    end if;
    return v_receipt_id;
  end if;
  if not exists (select 1 from public.financial_accounts where id = p_receiving_account_id
      and network_id = p_network_id and is_active and account_type in ('network','operational')) then
    raise exception 'Invalid receiving account';
  end if;
  if not exists (select 1 from public.financial_accounts where id = p_income_account_id
      and network_id = p_network_id and is_active and account_type = 'income') then
    raise exception 'Invalid income account';
  end if;
  select coalesce(sum(amount),0) into v_paid from public.payment_receipts
    where sale_id = p_sale_id and network_id = p_network_id;
  if p_amount > v_sale_total - v_paid then raise exception 'Payment exceeds outstanding sale balance'; end if;
  v_transaction_id := public.live_net_post_financial_transaction(
    p_network_id, 'income', 'تحصيل قيمة مبيعات بطاقات',
    'card-payment:' || md5(p_idempotency_key),
    jsonb_build_array(
      jsonb_build_object('account_id',p_receiving_account_id,'debit',p_amount,'credit',0),
      jsonb_build_object('account_id',p_income_account_id,'debit',0,'credit',p_amount)
    ), p_reference, now()
  );
  insert into public.payment_receipts(network_id, sale_id, account_id, amount, payment_method,
    reference, idempotency_key, received_by, financial_transaction_id)
  values (p_network_id, p_sale_id, p_receiving_account_id, p_amount, p_payment_method,
    p_reference, p_idempotency_key, auth.uid(), v_transaction_id)
  returning id into v_receipt_id;
  return v_receipt_id;
end; $ln_receipt$;

create or replace function public.live_net_receive_card_batch(
  p_network_id uuid, p_product_id uuid, p_batch_code text, p_quantity integer,
  p_unit_cost numeric, p_idempotency_key text
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_batch_id uuid;
  v_existing_product uuid;
  v_existing_quantity integer;
  v_existing_cost numeric(18,2);
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_quantity <= 0 or p_unit_cost < 0 then raise exception 'Invalid batch quantity or cost'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid idempotency key'; end if;
  if not exists (select 1 from public.card_products where id = p_product_id and network_id = p_network_id and is_active) then
    raise exception 'Card product not found or inactive';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_network_id::text || ':' || p_idempotency_key,0));
  select id, product_id, received_quantity, unit_cost
    into v_batch_id, v_existing_product, v_existing_quantity, v_existing_cost
    from public.card_batches where network_id = p_network_id and batch_code = trim(p_batch_code);
  if v_batch_id is not null then
    if v_existing_product <> p_product_id or v_existing_quantity <> p_quantity or v_existing_cost <> p_unit_cost
       or not exists (select 1 from public.card_inventory_movements
         where network_id = p_network_id and batch_id = v_batch_id
           and movement_type = 'receipt' and idempotency_key = p_idempotency_key) then
      raise exception 'Batch code already exists with different receipt details';
    end if;
    return v_batch_id;
  end if;
  insert into public.card_batches(network_id, product_id, batch_code, received_quantity, unit_cost, created_by)
    values (p_network_id, p_product_id, trim(p_batch_code), p_quantity, p_unit_cost, auth.uid()) returning id into v_batch_id;
  insert into public.card_inventory_movements(network_id, batch_id, movement_type, quantity, idempotency_key, created_by)
    values (p_network_id, v_batch_id, 'receipt', p_quantity, p_idempotency_key, auth.uid());
  return v_batch_id;
end; $$;

create or replace function public.live_net_sell_cards(
  p_network_id uuid, p_store_id uuid, p_product_id uuid, p_quantity integer,
  p_unit_price numeric, p_idempotency_key text, p_customer_reference text default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_sale_id uuid;
  v_existing_sale public.card_sales%rowtype;
  v_remaining integer := p_quantity;
  v_take integer;
  v_batch record;
  v_role text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select m.role into v_role from public.network_memberships m where m.network_id = p_network_id
    and m.user_id = auth.uid() and m.status = 'active';
  if v_role is null then raise exception 'Active network membership required'; end if;
  if v_role not in ('owner','admin','operator') then raise exception 'Role cannot sell cards'; end if;
  if v_role = 'operator' and not exists (select 1 from public.store_memberships sm
      where sm.store_id = p_store_id and sm.user_id = auth.uid() and sm.status = 'active'
      and sm.role in ('manager','operator')) then raise exception 'Operator is not assigned to this store'; end if;
  if not exists (select 1 from public.stores where id = p_store_id and network_id = p_network_id and status = 'active') then
    raise exception 'Store not found or inactive'; end if;
  if not exists (select 1 from public.card_products where id = p_product_id and network_id = p_network_id and is_active) then
    raise exception 'Card product not found or inactive'; end if;
  if p_quantity <= 0 or p_unit_price < 0 then raise exception 'Invalid sale quantity or price'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid idempotency key'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_network_id::text || ':' || p_idempotency_key,0));
  select * into v_existing_sale from public.card_sales
    where network_id = p_network_id and idempotency_key = p_idempotency_key;
  if found then
    if v_existing_sale.store_id <> p_store_id or v_existing_sale.product_id <> p_product_id
       or v_existing_sale.quantity <> p_quantity or v_existing_sale.unit_price <> p_unit_price
       or v_existing_sale.customer_reference is distinct from p_customer_reference then
      raise exception 'Sale idempotency key was reused with different details';
    end if;
    return v_existing_sale.id;
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_product_id::text,0));
  insert into public.card_sales(network_id, store_id, product_id, quantity, unit_price, customer_reference, idempotency_key, sold_by)
    values (p_network_id, p_store_id, p_product_id, p_quantity, p_unit_price, p_customer_reference, p_idempotency_key, auth.uid())
    returning id into v_sale_id;
  for v_batch in
    select b.id from public.card_batches b
    where b.network_id = p_network_id and b.product_id = p_product_id
    order by b.received_at, b.id for update of b
  loop
    exit when v_remaining = 0;
    select coalesce(sum(case when movement_type in ('receipt','adjustment_in','return') then quantity
      else -quantity end),0)::integer into v_take
      from public.card_inventory_movements where batch_id = v_batch.id;
    v_take := least(v_remaining, greatest(v_take,0));
    if v_take > 0 then
      insert into public.card_inventory_movements(network_id, batch_id, movement_type, quantity, reference_type, reference_id, idempotency_key, created_by)
        values (p_network_id, v_batch.id, 'sale', v_take, 'card_sale', v_sale_id,
          p_idempotency_key || ':' || v_batch.id::text, auth.uid());
      v_remaining := v_remaining - v_take;
    end if;
  end loop;
  if v_remaining > 0 then raise exception 'Insufficient card inventory'; end if;
  return v_sale_id;
end; $$;

alter table public.card_products enable row level security;
alter table public.card_batches enable row level security;
alter table public.card_inventory_movements enable row level security;
alter table public.card_sales enable row level security;
alter table public.payment_receipts enable row level security;
create policy card_products_read_member on public.card_products for select to authenticated using (public.live_net_can_access_operations(network_id));
create policy card_batches_read_member on public.card_batches for select to authenticated using (public.live_net_can_access_operations(network_id));
create policy card_movements_read_member on public.card_inventory_movements for select to authenticated using (public.live_net_can_access_operations(network_id));
create policy card_sales_read_member on public.card_sales for select to authenticated using (public.live_net_can_access_operations(network_id));
create policy payment_receipts_read_member on public.payment_receipts for select to authenticated using (public.live_net_can_access_operations(network_id));

revoke all on function public.live_net_record_card_payment(uuid,uuid,uuid,uuid,numeric,text,text,text) from public, anon;
grant execute on function public.live_net_record_card_payment(uuid,uuid,uuid,uuid,numeric,text,text,text) to authenticated;
revoke all on function public.live_net_receive_card_batch(uuid,uuid,text,integer,numeric,text) from public, anon;
revoke all on function public.live_net_sell_cards(uuid,uuid,uuid,integer,numeric,text,text) from public, anon;
grant execute on function public.live_net_receive_card_batch(uuid,uuid,text,integer,numeric,text) to authenticated;
grant execute on function public.live_net_sell_cards(uuid,uuid,uuid,integer,numeric,text,text) to authenticated;
grant select on public.card_products, public.card_batches, public.card_inventory_movements, public.card_batch_balances, public.card_sales, public.payment_receipts to authenticated;

commit;
