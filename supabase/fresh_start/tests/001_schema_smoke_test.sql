-- LIVE NET fresh-start schema smoke checks.
-- Run only after applying 001 through 012 in numeric order.
-- This script is read-only and creates no business or sample records.
do $$
declare
  v_table text;
  v_tables text[] := array[
    'profiles','networks','network_memberships','network_settings','stores',
    'financial_accounts','financial_transactions','financial_postings',
    'inventory_items','stock_movements','card_products','card_batches',
    'card_inventory_movements','card_sales','payment_receipts',
    'registered_devices','sync_events','maintenance_allocations','store_access_requests','store_orders','card_store_movements','store_payment_submissions'
  ];
begin
  foreach v_table in array v_tables loop
    if to_regclass('public.' || v_table) is null then
      raise exception 'Missing required table: public.%', v_table;
    end if;
    if not exists (
      select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relname = v_table and c.relrowsecurity
    ) then
      raise exception 'RLS is not enabled on public.%', v_table;
    end if;
  end loop;

  if to_regclass('public.financial_account_balances') is null
     or to_regclass('public.card_batch_balances') is null
     or to_regclass('public.card_store_balances') is null then
    raise exception 'One or more required balance views are missing';
  end if;
  if exists(select 1 from pg_publication where pubname='supabase_realtime')
     and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='store_orders') then
    raise exception 'Realtime publication is missing store_orders';
  end if;
  if not exists(select 1 from pg_trigger where tgname='card_store_movements_append_only' and not tgisinternal) then
    raise exception 'Store card movement append-only trigger is missing';
  end if;

  if to_regprocedure('public.live_net_can_access_operations(uuid)') is null then
    raise exception 'Missing operation-level access helper';
  end if;
  if to_regprocedure('public.live_net_create_network(text,text)') is null then
    raise exception 'Missing network creation RPC';
  end if;
  if to_regprocedure('public.live_net_post_financial_transaction(uuid,text,text,text,jsonb,text,timestamp with time zone)') is null then
    raise exception 'Missing financial posting RPC';
  end if;
  if to_regprocedure('public.live_net_record_card_payment(uuid,uuid,uuid,uuid,numeric,text,text,text)') is null then
    raise exception 'Missing card payment RPC';
  end if;
  if to_regprocedure('public.live_net_revoke_device(uuid,uuid)') is null then
    raise exception 'Missing device revocation RPC';
  end if;
  if to_regprocedure('public.live_net_create_store(uuid,uuid,text,text,text)') is null
     or to_regprocedure('public.live_net_create_inventory_item(uuid,text,text,text)') is null
     or to_regprocedure('public.live_net_create_card_product(uuid,text,numeric,integer)') is null
     or to_regprocedure('public.live_net_create_personal_account(uuid,uuid,text)') is null
     or to_regprocedure('public.live_net_add_network_member(uuid,uuid,text)') is null
     or to_regprocedure('public.live_net_add_store_member(uuid,uuid,uuid,text)') is null
     or to_regprocedure('public.live_net_update_network_settings(uuid,numeric,numeric,numeric,jsonb)') is null
     or to_regprocedure('public.live_net_write_audit_event(uuid,text,text,text,jsonb)') is null
     or to_regprocedure('public.live_net_list_joinable_networks()') is null
     or to_regprocedure('public.live_net_submit_store_access_request(uuid,text,text,text)') is null
     or to_regprocedure('public.live_net_review_store_access_request(uuid,boolean,text)') is null
     or to_regprocedure('public.live_net_submit_store_order(uuid,text,text,integer,numeric)') is null
     or to_regprocedure('public.live_net_review_store_order(uuid,boolean,text)') is null
     or to_regprocedure('public.live_net_set_network_member_status(uuid,uuid,text)') is null
     or to_regprocedure('public.live_net_post_account_entry(uuid,text,numeric,text,text)') is null
     or to_regprocedure('public.live_net_post_account_transfer(uuid,uuid,numeric,text,text)') is null
     or to_regprocedure('public.live_net_reverse_financial_transaction(uuid,text)') is null
     or to_regprocedure('public.live_net_deliver_cards_to_store(uuid,uuid,integer,text)') is null
     or to_regprocedure('public.live_net_sell_store_cards(uuid,uuid,integer,numeric,text,text)') is null
     or to_regprocedure('public.live_net_submit_store_payment(uuid,text,numeric,text,text,text,text)') is null
     or to_regprocedure('public.live_net_review_store_payment(uuid,boolean,uuid,text)') is null
     or to_regprocedure('public.live_net_review_store_access_request_as_role(uuid,boolean,text,text)') is null
     or to_regprocedure('public.live_net_approve_network_access_request(uuid,uuid,text)') is null then
    raise exception 'One or more management RPCs are missing';
  end if;
  raise notice 'LIVE NET schema smoke checks passed.';
end $$;
