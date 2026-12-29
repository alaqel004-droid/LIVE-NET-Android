-- LIVE NET: enforce one currency per network across financial operations.
-- Apply after migrations 001-008 in the NEW Supabase project only.
begin;

alter table public.networks
  add constraint networks_id_currency_uq unique (id,currency_code);

alter table public.card_products
  add constraint card_products_network_id_currency_uq unique (network_id,id,currency_code),
  add constraint card_products_network_currency_fk
    foreign key (network_id,currency_code)
    references public.networks(id,currency_code);

alter table public.financial_accounts
  add constraint financial_accounts_network_currency_fk
    foreign key (network_id,currency_code)
    references public.networks(id,currency_code);

alter table public.payment_receipts
  add constraint payment_receipts_network_id_currency_uq unique (network_id,id,currency_code),
  add constraint payment_receipts_network_currency_fk
    foreign key (network_id,currency_code)
    references public.networks(id,currency_code);

commit;
