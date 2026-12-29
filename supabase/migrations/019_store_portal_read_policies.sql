-- LIVE NET migration 019: scoped read access required by the store portal.
begin;

drop policy if exists networks_read_store_member on public.networks;
create policy networks_read_store_member
on public.networks for select to authenticated
using (
  exists (
    select 1 from public.stores s
    where s.network_id = networks.id
      and public.is_store_member(s.id)
  )
);

drop policy if exists card_products_read_store_member on public.card_products;
create policy card_products_read_store_member
on public.card_products for select to authenticated
using (
  exists (
    select 1 from public.stores s
    where s.network_id = card_products.network_id
      and public.is_store_member(s.id)
  )
);

commit;
