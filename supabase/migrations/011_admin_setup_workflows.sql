-- LIVE NET: administrator-only setup RPCs for financial accounts and card catalog.
-- Apply after migrations 001-010 in the NEW Supabase project only.
begin;

-- Settings rows use network_id as their entity identity (rather than id).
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
  if tg_op = 'DELETE' then return old; end if;
  v_row := to_jsonb(new);
  v_network_id := nullif(v_row ->> 'network_id','')::uuid;
  v_entity_id := coalesce(
    nullif(v_row ->> 'id','')::uuid,
    nullif(v_row ->> 'network_id','')::uuid
  );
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
  if v_actor_id is null then raise exception 'SYNC_EVENT_MISSING_ACTOR'; end if;
  v_operation := case when tg_op = 'INSERT' then 'INSERT' else 'UPDATE' end;

  insert into public.sync_events(
    network_id,entity_type,entity_id,operation,payload,actor_user_id,client_event_id
  ) values (
    v_network_id,tg_table_name,v_entity_id,v_operation,v_row,v_actor_id,gen_random_uuid()
  );
  return new;
end;
$$;

drop trigger if exists sync_capture_network_settings on public.network_settings;
create trigger sync_capture_network_settings after insert or update on public.network_settings
for each row execute function public.capture_sync_event();

create or replace function public.create_financial_account(
  p_network_id uuid,
  p_account_key text,
  p_account_name text,
  p_account_type text,
  p_owner_user_id uuid default null
)
returns public.financial_accounts
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network public.networks;
  v_result public.financial_accounts;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if length(trim(coalesce(p_account_key,''))) < 2
     or length(trim(coalesce(p_account_name,''))) < 2 then
    raise exception 'ACCOUNT_KEY_AND_NAME_REQUIRED';
  end if;
  if p_account_type not in ('cashbox','bank','network_fund','personal') then
    raise exception 'INVALID_ACCOUNT_TYPE';
  end if;

  select * into v_network from public.networks
  where id = p_network_id and is_active;
  if not found then raise exception 'NETWORK_NOT_ACTIVE'; end if;

  if p_account_type = 'personal' and p_owner_user_id is null then
    raise exception 'PERSONAL_ACCOUNT_OWNER_REQUIRED';
  end if;
  if p_owner_user_id is not null and not exists (
    select 1 from public.network_members
    where network_id = p_network_id and user_id = p_owner_user_id
  ) then raise exception 'ACCOUNT_OWNER_NOT_NETWORK_MEMBER'; end if;

  insert into public.financial_accounts(
    network_id,account_key,account_name,account_type,owner_user_id,currency_code
  ) values (
    p_network_id,trim(p_account_key),trim(p_account_name),p_account_type,
    p_owner_user_id,v_network.currency_code
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'FINANCIAL_ACCOUNT_CREATED',
          'financial_account',v_result.id,
          jsonb_build_object('account_key',v_result.account_key,'account_type',v_result.account_type));
  return v_result;
end;
$$;

create or replace function public.create_card_product(
  p_network_id uuid,
  p_name text,
  p_denomination_minor bigint
)
returns public.card_products
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network public.networks;
  v_result public.card_products;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if length(trim(coalesce(p_name,''))) < 2 then raise exception 'PRODUCT_NAME_REQUIRED'; end if;
  if p_denomination_minor is null or p_denomination_minor <= 0 then
    raise exception 'INVALID_DENOMINATION';
  end if;

  select * into v_network from public.networks
  where id = p_network_id and is_active;
  if not found then raise exception 'NETWORK_NOT_ACTIVE'; end if;

  insert into public.card_products(network_id,name,denomination_minor,currency_code)
  values (p_network_id,trim(p_name),p_denomination_minor,v_network.currency_code)
  returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'CARD_PRODUCT_CREATED',
          'card_product',v_result.id,
          jsonb_build_object('denomination_minor',p_denomination_minor));
  return v_result;
end;
$$;

create or replace function public.create_card_batch(
  p_network_id uuid,
  p_product_id uuid,
  p_batch_label text,
  p_quantity integer,
  p_unit_cost_minor bigint default 0
)
returns public.card_batches
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result public.card_batches;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if length(trim(coalesce(p_batch_label,''))) < 1 then raise exception 'BATCH_LABEL_REQUIRED'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'INVALID_BATCH_QUANTITY'; end if;
  if p_unit_cost_minor is null or p_unit_cost_minor < 0 then raise exception 'INVALID_UNIT_COST'; end if;
  if not exists (
    select 1 from public.card_products
    where id = p_product_id and network_id = p_network_id and is_active
  ) then raise exception 'PRODUCT_NOT_AVAILABLE'; end if;

  insert into public.card_batches(
    network_id,product_id,batch_label,quantity_received,quantity_remaining,
    unit_cost_minor,created_by
  ) values (
    p_network_id,p_product_id,trim(p_batch_label),p_quantity,p_quantity,
    p_unit_cost_minor,(select auth.uid())
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'CARD_BATCH_CREATED',
          'card_batch',v_result.id,
          jsonb_build_object('product_id',p_product_id,'quantity',p_quantity));
  return v_result;
end;
$$;

create or replace function public.update_network_settings(
  p_network_id uuid,
  p_maintenance_fund_percent numeric
)
returns public.network_settings
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result public.network_settings;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_maintenance_fund_percent is null
     or p_maintenance_fund_percent < 0 or p_maintenance_fund_percent > 100 then
    raise exception 'INVALID_MAINTENANCE_PERCENT';
  end if;

  insert into public.network_settings(network_id,maintenance_fund_percent,updated_by,updated_at)
  values (p_network_id,p_maintenance_fund_percent,(select auth.uid()),now())
  on conflict (network_id) do update
    set maintenance_fund_percent = excluded.maintenance_fund_percent,
        updated_by = excluded.updated_by,
        updated_at = excluded.updated_at
  returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'NETWORK_SETTINGS_UPDATED',
          'network_settings',p_network_id,
          jsonb_build_object('maintenance_fund_percent',p_maintenance_fund_percent));
  return v_result;
end;
$$;

revoke execute on function public.capture_sync_event() from public, anon, authenticated;
revoke execute on function public.create_financial_account(uuid,text,text,text,uuid) from public, anon;
revoke execute on function public.create_card_product(uuid,text,bigint) from public, anon;
revoke execute on function public.create_card_batch(uuid,uuid,text,integer,bigint) from public, anon;
revoke execute on function public.update_network_settings(uuid,numeric) from public, anon;
grant execute on function public.create_financial_account(uuid,text,text,text,uuid) to authenticated;
grant execute on function public.create_card_product(uuid,text,bigint) to authenticated;
grant execute on function public.create_card_batch(uuid,uuid,text,integer,bigint) to authenticated;
grant execute on function public.update_network_settings(uuid,numeric) to authenticated;

commit;
