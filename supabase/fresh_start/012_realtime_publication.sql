-- LIVE NET: publish network-scoped business tables for authenticated Postgres Changes subscriptions.
-- Depends on 001 through 011. RLS remains the authorization boundary.
begin;

do $ln_realtime_publication$
declare
  v_table text;
  v_tables text[] := array[
    'network_memberships',
    'stores',
    'financial_accounts',
    'financial_transactions',
    'financial_postings',
    'inventory_items',
    'stock_movements',
    'card_products',
    'card_batches',
    'card_inventory_movements',
    'card_sales',
    'payment_receipts',
    'maintenance_allocations',
    'sync_events',
    'store_access_requests',
    'store_orders',
    'card_store_movements',
    'store_payment_submissions'
  ];
begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime') then
    foreach v_table in array v_tables loop
      if to_regclass('public.'||v_table) is not null
         and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename=v_table) then
        execute format('alter publication supabase_realtime add table public.%I',v_table);
      end if;
    end loop;
  end if;
end; $ln_realtime_publication$;

commit;
