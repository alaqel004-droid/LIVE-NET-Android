-- LIVE NET: give store inventory rows a stable sync identity.
-- The business key remains (store_id, product_id); this UUID is for event identity.
-- Apply after migrations 001-011 in the NEW Supabase project only.
begin;

alter table public.store_card_inventory
  add column id uuid not null default gen_random_uuid();

alter table public.store_card_inventory
  add constraint store_card_inventory_id_uq unique (id);

commit;
