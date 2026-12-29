-- LIVE NET: card stock ledger and store payment receipts.
-- Apply after 001 and 002 in the NEW Supabase project only.
begin;

create table public.store_card_inventory (
  network_id uuid not null references public.networks(id) on delete restrict,
  store_id uuid not null references public.stores(id) on delete restrict,
  product_id uuid not null references public.card_products(id) on delete restrict,
  quantity_available integer not null default 0 check (quantity_available >= 0),
  updated_at timestamptz not null default now(),
  primary key (store_id, product_id)
);

create table public.card_inventory_movements (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  store_id uuid not null references public.stores(id) on delete restrict,
  product_id uuid not null references public.card_products(id) on delete restrict,
  batch_id uuid references public.card_batches(id) on delete restrict,
  movement_type text not null check (movement_type in ('DELIVERY','SALE','RETURN','ADJUSTMENT')),
  quantity_delta integer not null check (quantity_delta <> 0),
  reference_id uuid,
  note text not null default '',
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

create index card_inventory_movements_store_idx
on public.card_inventory_movements(store_id, created_at desc);
create index store_card_inventory_network_idx
on public.store_card_inventory(network_id, store_id);

create table public.payment_receipts (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  store_id uuid not null references public.stores(id) on delete restrict,
  receipt_number text not null,
  amount_minor bigint not null check (amount_minor > 0),
  currency_code text not null,
  payment_method text not null check (payment_method in ('CASH','BANK_TRANSFER')),
  transfer_reference text,
  status text not null default 'PENDING' check (status in ('PENDING','CONFIRMED','REJECTED')),
  note text not null default '',
  submitted_by uuid not null references auth.users(id) on delete restrict,
  reviewed_by uuid references auth.users(id) on delete restrict,
  reviewed_at timestamptz,
  financial_entry_id uuid references public.financial_entries(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (network_id, receipt_number)
);

create index payment_receipts_network_status_idx
on public.payment_receipts(network_id, status, created_at desc);

alter table public.store_card_inventory enable row level security;
alter table public.card_inventory_movements enable row level security;
alter table public.payment_receipts enable row level security;

create policy store_inventory_read_authorized on public.store_card_inventory
for select to authenticated
using (public.is_network_admin(network_id) or public.is_store_member(store_id));

create policy inventory_movements_read_authorized on public.card_inventory_movements
for select to authenticated
using (public.is_network_admin(network_id) or public.is_store_member(store_id));

create policy payment_receipts_read_authorized on public.payment_receipts
for select to authenticated
using (public.is_network_admin(network_id) or public.is_store_member(store_id));

grant select on public.store_card_inventory, public.card_inventory_movements, public.payment_receipts to authenticated;

-- Deliver stock from a network batch to a store. Batch decrement and store credit
-- are committed atomically, with row locks preventing concurrent over-allocation.
create or replace function public.deliver_cards_to_store(
  p_batch_id uuid,
  p_store_id uuid,
  p_quantity integer,
  p_note text default ''
)
returns public.card_inventory_movements
language plpgsql security definer set search_path = ''
as $$
declare
  v_batch public.card_batches;
  v_network_id uuid;
  v_result public.card_inventory_movements;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'INVALID_QUANTITY'; end if;

  select * into v_batch from public.card_batches where id = p_batch_id for update;
  if not found then raise exception 'BATCH_NOT_FOUND'; end if;
  if not public.is_network_admin(v_batch.network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if v_batch.quantity_remaining < p_quantity then raise exception 'INSUFFICIENT_BATCH_STOCK'; end if;

  select s.network_id into v_network_id
  from public.stores s
  where s.id = p_store_id and s.network_id = v_batch.network_id
    and s.is_active and s.archived_at is null;
  if v_network_id is null then raise exception 'STORE_NOT_AVAILABLE'; end if;

  update public.card_batches
  set quantity_remaining = quantity_remaining - p_quantity
  where id = p_batch_id;

  insert into public.store_card_inventory(network_id,store_id,product_id,quantity_available,updated_at)
  values (v_network_id,p_store_id,v_batch.product_id,p_quantity,now())
  on conflict (store_id,product_id)
  do update set quantity_available = public.store_card_inventory.quantity_available + excluded.quantity_available,
                updated_at = now();

  insert into public.card_inventory_movements(
    network_id,store_id,product_id,batch_id,movement_type,quantity_delta,note,created_by
  ) values (
    v_network_id,p_store_id,v_batch.product_id,p_batch_id,'DELIVERY',p_quantity,
    coalesce(p_note,''),(select auth.uid())
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_network_id,(select auth.uid()),'CARDS_DELIVERED','card_inventory',v_result.id,
          jsonb_build_object('store_id',p_store_id,'product_id',v_batch.product_id,'quantity',p_quantity));
  return v_result;
end;
$$;

-- Record cards sold by a store. The inventory row is locked to prevent negative stock.
create or replace function public.record_store_card_sale(
  p_store_id uuid,
  p_product_id uuid,
  p_quantity integer,
  p_unit_price_minor bigint
)
returns public.card_sales
language plpgsql security definer set search_path = ''
as $$
declare
  v_network_id uuid;
  v_balance integer;
  v_result public.card_sales;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'INVALID_QUANTITY'; end if;
  if p_unit_price_minor is null or p_unit_price_minor < 0 then raise exception 'INVALID_PRICE'; end if;
  if not public.is_store_member(p_store_id) then raise exception 'NOT_AUTHORIZED'; end if;

  select s.network_id into v_network_id
  from public.stores s
  where s.id = p_store_id and s.is_active and s.archived_at is null;
  if v_network_id is null then raise exception 'STORE_NOT_AVAILABLE'; end if;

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
    network_id,store_id,product_id,quantity,unit_price_minor,created_by
  ) values (
    v_network_id,p_store_id,p_product_id,p_quantity,p_unit_price_minor,(select auth.uid())
  ) returning * into v_result;

  insert into public.card_inventory_movements(
    network_id,store_id,product_id,movement_type,quantity_delta,reference_id,note,created_by
  ) values (
    v_network_id,p_store_id,p_product_id,'SALE',-p_quantity,v_result.id,
    'Store card sale',(select auth.uid())
  );

  return v_result;
end;
$$;

-- Submit a payment receipt. Confirmation and accounting entry are separate
-- so a store cannot self-confirm a payment.
create or replace function public.submit_payment_receipt(
  p_store_id uuid,
  p_receipt_number text,
  p_amount_minor bigint,
  p_payment_method text,
  p_transfer_reference text default null,
  p_note text default ''
)
returns public.payment_receipts
language plpgsql security definer set search_path = ''
as $$
declare
  v_network_id uuid;
  v_currency text;
  v_result public.payment_receipts;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_store_member(p_store_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_amount_minor is null or p_amount_minor <= 0 then raise exception 'INVALID_AMOUNT'; end if;
  if length(trim(coalesce(p_receipt_number,''))) < 2 then raise exception 'RECEIPT_NUMBER_REQUIRED'; end if;
  if p_payment_method not in ('CASH','BANK_TRANSFER') then raise exception 'INVALID_PAYMENT_METHOD'; end if;
  if p_payment_method = 'BANK_TRANSFER' and length(trim(coalesce(p_transfer_reference,''))) = 0 then
    raise exception 'TRANSFER_REFERENCE_REQUIRED';
  end if;

  select s.network_id,n.currency_code into v_network_id,v_currency
  from public.stores s join public.networks n on n.id = s.network_id
  where s.id = p_store_id and s.is_active and s.archived_at is null and n.is_active;
  if v_network_id is null then raise exception 'STORE_NOT_AVAILABLE'; end if;

  insert into public.payment_receipts(
    network_id,store_id,receipt_number,amount_minor,currency_code,payment_method,
    transfer_reference,note,submitted_by
  ) values (
    v_network_id,p_store_id,trim(p_receipt_number),p_amount_minor,v_currency,p_payment_method,
    nullif(trim(coalesce(p_transfer_reference,'')),''),coalesce(p_note,''),(select auth.uid())
  ) returning * into v_result;

  return v_result;
end;
$$;

-- Confirm a receipt once, posting exactly one immutable financial income entry.
create or replace function public.review_payment_receipt(
  p_receipt_id uuid,
  p_confirm boolean,
  p_financial_account_id uuid,
  p_review_note text default null
)
returns public.payment_receipts
language plpgsql security definer set search_path = ''
as $$
declare
  v_receipt public.payment_receipts;
  v_account public.financial_accounts;
  v_entry_id uuid;
begin
  select * into v_receipt from public.payment_receipts where id = p_receipt_id for update;
  if not found then raise exception 'RECEIPT_NOT_FOUND'; end if;
  if not public.is_network_admin(v_receipt.network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if v_receipt.status <> 'PENDING' then raise exception 'RECEIPT_ALREADY_REVIEWED'; end if;

  if p_confirm then
    select * into v_account
    from public.financial_accounts
    where id = p_financial_account_id
      and network_id = v_receipt.network_id
      and is_active
      and currency_code = v_receipt.currency_code
    for update;
    if not found then raise exception 'FINANCIAL_ACCOUNT_NOT_AVAILABLE'; end if;

    insert into public.financial_entries(
      network_id,account_id,entry_type,amount_minor,currency_code,description,
      reference_type,reference_id,created_by
    ) values (
      v_receipt.network_id,v_account.id,'INCOME',v_receipt.amount_minor,
      v_receipt.currency_code,'Store payment receipt ' || v_receipt.receipt_number,
      'payment_receipt',v_receipt.id,(select auth.uid())
    ) returning id into v_entry_id;
  elsif length(trim(coalesce(p_review_note,''))) = 0 then
    raise exception 'REJECTION_REASON_REQUIRED';
  end if;

  update public.payment_receipts
  set status = case when p_confirm then 'CONFIRMED' else 'REJECTED' end,
      reviewed_by = (select auth.uid()), reviewed_at = now(),
      financial_entry_id = v_entry_id,
      note = case when p_confirm then note else concat_ws(' | ',note,trim(p_review_note)) end
  where id = p_receipt_id returning * into v_receipt;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (
    v_receipt.network_id,(select auth.uid()),
    case when p_confirm then 'PAYMENT_CONFIRMED' else 'PAYMENT_REJECTED' end,
    'payment_receipt',v_receipt.id,
    jsonb_build_object('amount_minor',v_receipt.amount_minor,'financial_entry_id',v_entry_id)
  );
  return v_receipt;
end;
$$;

-- Append-only ledgers and RPC-only writes.
create or replace function public.prevent_ledger_mutation()
returns trigger language plpgsql set search_path = ''
as $$ begin raise exception 'LEDGER_ROWS_ARE_IMMUTABLE'; end; $$;

create trigger card_inventory_movements_no_mutation
before update or delete on public.card_inventory_movements
for each row execute function public.prevent_ledger_mutation();

create trigger payment_receipts_no_delete
before delete on public.payment_receipts
for each row execute function public.prevent_ledger_mutation();

revoke insert, update, delete on public.store_card_inventory,
  public.card_inventory_movements, public.payment_receipts from authenticated;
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

commit;
