-- LIVE NET: server-generated, admin-scoped incremental synchronization feed.
-- Apply after migrations 001-009 in the NEW Supabase project only.
begin;

-- A network member must not be able to read the raw network-wide event stream.
drop policy if exists sync_events_member_read on public.sync_events;
create policy sync_events_admin_read on public.sync_events
for select to authenticated
using (public.is_network_admin(network_id));
revoke select on public.sync_events from authenticated;

-- Events are generated from committed business-table changes, never accepted
-- as arbitrary JSON writes from an Android client.
create or replace function public.capture_sync_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row jsonb;
  v_network_id uuid;
  v_entity_id uuid;
  v_actor_id uuid;
  v_operation text;
begin
  if tg_op = 'DELETE' then
    return old;
  end if;

  v_row := to_jsonb(new);
  v_network_id := nullif(v_row ->> 'network_id','')::uuid;
  v_entity_id := nullif(v_row ->> 'id','')::uuid;
  v_actor_id := coalesce(
    (select auth.uid()),
    nullif(v_row ->> 'created_by','')::uuid,
    nullif(v_row ->> 'submitted_by','')::uuid,
    nullif(v_row ->> 'reviewed_by','')::uuid,
    nullif(v_row ->> 'updated_by','')::uuid,
    nullif(v_row ->> 'user_id','')::uuid
  );

  if v_network_id is null or v_entity_id is null then
    raise exception 'SYNC_EVENT_MISSING_ENTITY_CONTEXT';
  end if;
  if v_actor_id is null then
    raise exception 'SYNC_EVENT_MISSING_ACTOR';
  end if;

  v_operation := case when tg_op = 'INSERT' then 'INSERT' else 'UPDATE' end;

  insert into public.sync_events(
    network_id,entity_type,entity_id,operation,payload,
    actor_user_id,client_event_id
  ) values (
    v_network_id,tg_table_name,v_entity_id,v_operation,v_row,
    v_actor_id,gen_random_uuid()
  );

  return new;
end;
$$;

-- Install only on tables whose rows are meaningful sync entities.
drop trigger if exists sync_capture_stores on public.stores;
create trigger sync_capture_stores after insert or update on public.stores
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_store_applications on public.store_applications;
create trigger sync_capture_store_applications after insert or update on public.store_applications
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_orders on public.orders;
create trigger sync_capture_orders after insert or update on public.orders
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_card_products on public.card_products;
create trigger sync_capture_card_products after insert or update on public.card_products
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_card_batches on public.card_batches;
create trigger sync_capture_card_batches after insert or update on public.card_batches
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_card_sales on public.card_sales;
create trigger sync_capture_card_sales after insert or update on public.card_sales
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_financial_accounts on public.financial_accounts;
create trigger sync_capture_financial_accounts after insert or update on public.financial_accounts
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_financial_entries on public.financial_entries;
create trigger sync_capture_financial_entries after insert on public.financial_entries
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_store_card_inventory on public.store_card_inventory;
create trigger sync_capture_store_card_inventory after insert or update on public.store_card_inventory
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_card_inventory_movements on public.card_inventory_movements;
create trigger sync_capture_card_inventory_movements after insert on public.card_inventory_movements
for each row execute function public.capture_sync_event();

drop trigger if exists sync_capture_payment_receipts on public.payment_receipts;
create trigger sync_capture_payment_receipts after insert or update on public.payment_receipts
for each row execute function public.capture_sync_event();

-- Cursor-based incremental pull. Cursor is (created_at,id) to avoid skipping
-- rows sharing the same timestamp. Only active network administrators may call it.
create or replace function public.pull_network_sync_events(
  p_network_id uuid,
  p_after_created_at timestamptz default '-infinity',
  p_after_event_id uuid default '00000000-0000-0000-0000-000000000000',
  p_limit integer default 200
)
returns setof public.sync_events
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'INVALID_SYNC_PAGE_SIZE';
  end if;

  return query
  select e.*
  from public.sync_events e
  where e.network_id = p_network_id
    and (e.created_at,e.id) > (coalesce(p_after_created_at,'-infinity'::timestamptz),coalesce(p_after_event_id,'00000000-0000-0000-0000-000000000000'::uuid))
  order by e.created_at,e.id
  limit p_limit;
end;
$$;

revoke execute on function public.capture_sync_event() from public, anon, authenticated;
revoke execute on function public.pull_network_sync_events(uuid,timestamptz,uuid,integer) from public, anon;
grant execute on function public.pull_network_sync_events(uuid,timestamptz,uuid,integer) to authenticated;

commit;
