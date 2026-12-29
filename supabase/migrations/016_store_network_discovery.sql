-- LIVE NET migration 016: authenticated discovery of active networks.
-- Allows pending accounts to submit a store application without granting table-wide network reads.
begin;

create or replace function public.list_active_networks()
returns table(network_id uuid, network_name text, currency_code text)
language sql
stable
security definer
set search_path = ''
as $$
  select n.id, n.name, n.currency_code
  from public.networks n
  where n.is_active
  order by n.name, n.created_at;
$$;

revoke all on function public.list_active_networks() from public, anon;
grant execute on function public.list_active_networks() to authenticated;

commit;
