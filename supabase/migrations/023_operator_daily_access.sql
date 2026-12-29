-- LIVE NET migration 023: scoped operator access to daily store/order operations.
begin;

create or replace function public.is_network_operator(p_network_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.network_members nm
    join public.user_profiles up on up.user_id = nm.user_id
    where nm.network_id = p_network_id
      and nm.user_id = (select auth.uid())
      and nm.member_role in ('admin','operator')
      and up.is_active
  );
$$;

revoke execute on function public.is_network_operator(uuid) from public, anon;
grant execute on function public.is_network_operator(uuid) to authenticated;

drop policy if exists stores_read_authorized on public.stores;
create policy stores_read_authorized on public.stores for select to authenticated
using (public.is_network_member(network_id) or public.is_store_member(id));

drop policy if exists orders_read_authorized on public.orders;
create policy orders_read_authorized on public.orders for select to authenticated
using (public.is_network_member(network_id) or public.is_store_member(store_id));

drop policy if exists card_batches_admin_read on public.card_batches;
create policy card_batches_admin_read on public.card_batches for select to authenticated
using (public.is_network_operator(network_id));

drop policy if exists card_sales_read_authorized on public.card_sales;
create policy card_sales_read_authorized on public.card_sales for select to authenticated
using (public.is_network_operator(network_id) or public.is_store_member(store_id));

drop policy if exists store_inventory_read_authorized on public.store_card_inventory;
create policy store_inventory_read_authorized on public.store_card_inventory for select to authenticated
using (public.is_network_operator(network_id) or public.is_store_member(store_id));

drop policy if exists inventory_movements_read_authorized on public.card_inventory_movements;
create policy inventory_movements_read_authorized on public.card_inventory_movements for select to authenticated
using (public.is_network_operator(network_id) or public.is_store_member(store_id));

create or replace function public.review_store_order(
  p_order_id uuid, p_approve boolean, p_rejection_reason text default null
)
returns public.orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders;
begin
  select * into v_order from public.orders where id = p_order_id for update;
  if not found then raise exception 'ORDER_NOT_FOUND'; end if;
  if not public.is_network_operator(v_order.network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_approve is null then raise exception 'APPROVAL_DECISION_REQUIRED'; end if;
  if v_order.status <> 'PENDING' then raise exception 'ORDER_ALREADY_REVIEWED'; end if;
  if not p_approve and coalesce(length(trim(p_rejection_reason)),0) = 0 then
    raise exception 'REJECTION_REASON_REQUIRED';
  end if;

  update public.orders
  set status = case when p_approve then 'APPROVED' else 'REJECTED' end,
      rejection_reason = case when p_approve then null else trim(p_rejection_reason) end,
      reviewed_by = (select auth.uid()), reviewed_at = now()
  where id = p_order_id returning * into v_order;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (v_order.network_id,(select auth.uid()),
          case when p_approve then 'ORDER_APPROVED' else 'ORDER_REJECTED' end,
          'order',v_order.id,jsonb_build_object('reason',v_order.rejection_reason));

  return v_order;
end;
$$;

revoke execute on function public.review_store_order(uuid,boolean,text) from public, anon;
grant execute on function public.review_store_order(uuid,boolean,text) to authenticated;

commit;
