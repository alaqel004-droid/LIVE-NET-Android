-- LIVE NET: enforce tenant/network consistency at the database constraint layer.
-- Apply after migrations 001-005 in the NEW Supabase project only.
begin;

-- Candidate keys required by composite foreign keys. These ensure that a row's
-- network_id cannot disagree with the network of its referenced parent row.
alter table public.stores
  add constraint stores_network_id_id_uq unique (network_id,id);
alter table public.card_products
  add constraint card_products_network_id_id_uq unique (network_id,id);
alter table public.card_batches
  add constraint card_batches_network_id_id_uq unique (network_id,id);
alter table public.financial_accounts
  add constraint financial_accounts_network_id_id_uq unique (network_id,id),
  add constraint financial_accounts_network_id_id_currency_uq unique (network_id,id,currency_code);

-- Orders must belong to the same network as their store.
alter table public.orders
  add constraint orders_store_same_network_fk
  foreign key (network_id,store_id)
  references public.stores(network_id,id);

-- Products and batches cannot be mixed across networks.
alter table public.card_batches
  add constraint card_batches_product_same_network_fk
  foreign key (network_id,product_id)
  references public.card_products(network_id,id);

alter table public.card_sales
  add constraint card_sales_store_same_network_fk
  foreign key (network_id,store_id)
  references public.stores(network_id,id),
  add constraint card_sales_product_same_network_fk
  foreign key (network_id,product_id)
  references public.card_products(network_id,id);

-- Financial entries must reference an account in the same network and currency.
alter table public.financial_entries
  add constraint financial_entries_account_same_network_currency_fk
  foreign key (network_id,account_id,currency_code)
  references public.financial_accounts(network_id,id,currency_code);

-- Store inventory, movement history and receipts are tenant-scoped at storage level.
alter table public.store_card_inventory
  add constraint store_inventory_store_same_network_fk
  foreign key (network_id,store_id)
  references public.stores(network_id,id),
  add constraint store_inventory_product_same_network_fk
  foreign key (network_id,product_id)
  references public.card_products(network_id,id);

alter table public.card_inventory_movements
  add constraint inventory_movements_store_same_network_fk
  foreign key (network_id,store_id)
  references public.stores(network_id,id),
  add constraint inventory_movements_product_same_network_fk
  foreign key (network_id,product_id)
  references public.card_products(network_id,id),
  add constraint inventory_movements_batch_same_network_fk
  foreign key (network_id,batch_id)
  references public.card_batches(network_id,id);

alter table public.payment_receipts
  add constraint payment_receipts_store_same_network_fk
  foreign key (network_id,store_id)
  references public.stores(network_id,id);

-- A payment's financial entry must belong to the same network. Currency is
-- already validated in review_payment_receipt and enforced on financial_entries.
-- Keep the existing single-column FK too, so receipt linkage remains explicit.
alter table public.payment_receipts
  add constraint payment_receipts_financial_entry_same_network_fk
  foreign key (network_id,financial_entry_id)
  references public.financial_entries(network_id,id);

create unique index if not exists financial_entries_network_id_uq
on public.financial_entries(network_id,id);

-- A batch label is unique within a network, avoiding ambiguous stock batches.
create unique index if not exists card_batches_network_label_uq
on public.card_batches(network_id,lower(trim(batch_label)));

commit;
