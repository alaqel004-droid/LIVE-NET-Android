-- LIVE NET fresh database: controlled management RPCs for core records and access.
-- Depends on 001 through 007.
begin;

create or replace function public.live_net_create_store(p_network_id uuid, p_name text)
returns uuid language plpgsql security definer set search_path = '' as $ln_store$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_name is null or length(trim(p_name)) not between 1 and 120 then raise exception 'Invalid store name'; end if;
  insert into public.stores(network_id, name) values (p_network_id, trim(p_name)) returning id into v_id;
  return v_id;
end; $ln_store$;

create or replace function public.live_net_create_inventory_item(
  p_network_id uuid, p_name text, p_unit text default 'piece', p_sku text default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_item$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_name is null or length(trim(p_name)) not between 1 and 160 then raise exception 'Invalid inventory item name'; end if;
  insert into public.inventory_items(network_id, name, unit, sku)
    values (p_network_id, trim(p_name), coalesce(nullif(trim(p_unit),''),'piece'), nullif(trim(p_sku),'')) returning id into v_id;
  return v_id;
end; $ln_item$;

create or replace function public.live_net_create_card_product(
  p_network_id uuid, p_name text, p_denomination numeric, p_validity_days integer default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_card$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_name is null or length(trim(p_name)) not between 1 and 160 or p_denomination is null or p_denomination <= 0 then raise exception 'Invalid card product details'; end if;
  insert into public.card_products(network_id, name, denomination, validity_days)
    values (p_network_id, trim(p_name), p_denomination, p_validity_days) returning id into v_id;
  return v_id;
end; $ln_card$;

create or replace function public.live_net_create_personal_account(
  p_network_id uuid, p_owner_user_id uuid, p_name text
) returns uuid language plpgsql security definer set search_path = '' as $ln_personal$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_owner_user_id is null or not exists (select 1 from public.network_memberships
    where network_id = p_network_id and user_id = p_owner_user_id and status = 'active') then
    raise exception 'Personal account owner must be an active network member';
  end if;
  if p_name is null or length(trim(p_name)) not between 1 and 120 then raise exception 'Invalid personal account name'; end if;
  insert into public.financial_accounts(network_id, account_type, name, owner_user_id)
    values (p_network_id, 'personal', trim(p_name), p_owner_user_id) returning id into v_id;
  return v_id;
end; $ln_personal$;

create or replace function public.live_net_add_network_member(
  p_network_id uuid, p_user_id uuid, p_role text default 'operator'
) returns uuid language plpgsql security definer set search_path = '' as $ln_member$
declare v_id uuid; v_actor_role text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select role into v_actor_role from public.network_memberships
    where network_id = p_network_id and user_id = auth.uid() and status = 'active';
  if v_actor_role not in ('owner','admin') or v_actor_role is null then raise exception 'Network administrator permission required'; end if;
  if p_role not in ('admin','operator','viewer') then raise exception 'Unsupported member role'; end if;
  if p_role = 'admin' and v_actor_role <> 'owner' then raise exception 'Only the owner can assign administrator access'; end if;
  if exists (select 1 from public.network_memberships where network_id = p_network_id and user_id = p_user_id and role = 'owner') then
    raise exception 'The owner membership cannot be changed by this function';
  end if;
  if v_actor_role <> 'owner' and exists (select 1 from public.network_memberships where network_id = p_network_id and user_id = p_user_id and role = 'admin') then
    raise exception 'Only the owner can change administrator membership';
  end if;
  if not exists (select 1 from public.profiles where id = p_user_id) then raise exception 'User profile not found'; end if;
  insert into public.network_memberships(network_id, user_id, role, status)
    values (p_network_id, p_user_id, p_role, 'active')
    on conflict (network_id, user_id) do update set role = excluded.role, status = 'active'
    returning id into v_id;
  return v_id;
end; $ln_member$;

create or replace function public.live_net_add_store_member(
  p_network_id uuid, p_store_id uuid, p_user_id uuid, p_role text default 'operator'
) returns uuid language plpgsql security definer set search_path = '' as $ln_store_member$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_role not in ('manager','operator','viewer') then raise exception 'Unsupported store role'; end if;
  if not exists (select 1 from public.stores where id = p_store_id and network_id = p_network_id) then raise exception 'Store not found in this network'; end if;
  if not exists (select 1 from public.network_memberships where network_id = p_network_id and user_id = p_user_id and status = 'active') then raise exception 'User must be an active network member'; end if;
  insert into public.store_memberships(store_id, user_id, role, status)
    values (p_store_id, p_user_id, p_role, 'active')
    on conflict (store_id, user_id) do update set role = excluded.role, status = 'active'
    returning id into v_id;
  return v_id;
end; $ln_store_member$;

revoke all on function public.live_net_create_store(uuid,text) from public, anon;
revoke all on function public.live_net_create_inventory_item(uuid,text,text,text) from public, anon;
revoke all on function public.live_net_create_card_product(uuid,text,numeric,integer) from public, anon;
revoke all on function public.live_net_create_personal_account(uuid,uuid,text) from public, anon;
revoke all on function public.live_net_add_network_member(uuid,uuid,text) from public, anon;
revoke all on function public.live_net_add_store_member(uuid,uuid,uuid,text) from public, anon;
grant execute on function public.live_net_create_store(uuid,text) to authenticated;
grant execute on function public.live_net_create_inventory_item(uuid,text,text,text) to authenticated;
grant execute on function public.live_net_create_card_product(uuid,text,numeric,integer) to authenticated;
grant execute on function public.live_net_create_personal_account(uuid,uuid,text) to authenticated;
grant execute on function public.live_net_add_network_member(uuid,uuid,text) to authenticated;
grant execute on function public.live_net_add_store_member(uuid,uuid,uuid,text) to authenticated;

commit;