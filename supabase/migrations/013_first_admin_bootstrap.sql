-- LIVE NET: safe one-time first-network and first-administrator bootstrap.
-- The first authenticated account can claim setup exactly once; concurrent claims serialize.
-- Apply after migrations 001-012 in the NEW, EMPTY Supabase project only.
begin;

create or replace function public.bootstrap_first_network(
  p_network_name text,
  p_currency_code text,
  p_timezone text default 'Asia/Riyadh'
)
returns public.networks
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := (select auth.uid());
  v_network public.networks;
  v_currency text := upper(trim(coalesce(p_currency_code,'')));
  v_timezone text := trim(coalesce(p_timezone,''));
begin
  if v_user_id is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if length(trim(coalesce(p_network_name,''))) < 2 then
    raise exception 'NETWORK_NAME_REQUIRED';
  end if;
  if v_currency !~ '^[A-Z]{3}$' then
    raise exception 'VALID_THREE_LETTER_CURRENCY_REQUIRED';
  end if;
  if v_timezone = '' or not exists (
    select 1 from pg_catalog.pg_timezone_names where name = v_timezone
  ) then
    raise exception 'INVALID_TIMEZONE';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('livenet:first-network-bootstrap'));

  if exists (select 1 from public.networks) then
    raise exception 'NETWORK_ALREADY_INITIALIZED';
  end if;

  if not exists (select 1 from public.user_profiles where user_id = v_user_id) then
    raise exception 'USER_PROFILE_NOT_READY';
  end if;

  insert into public.networks(name,currency_code,timezone)
  values (trim(p_network_name),v_currency,v_timezone)
  returning * into v_network;

  insert into public.network_members(network_id,user_id,member_role)
  values (v_network.id,v_user_id,'admin');

  update public.user_profiles
  set role = 'admin', is_active = true, updated_at = now()
  where user_id = v_user_id;

  insert into public.network_settings(network_id,maintenance_fund_percent,updated_by)
  values (v_network.id,0,v_user_id);

  -- Create the two network-owned base accounts only. Personal accounts are
  -- intentionally created later after their respective owners are selected.
  insert into public.financial_accounts(
    network_id,account_key,account_name,account_type,owner_user_id,currency_code
  ) values
    (v_network.id,'MAIN_CASHBOX','الصندوق الرئيسي','cashbox',null,v_currency),
    (v_network.id,'MAINTENANCE_FUND','صندوق الصيانة والتطوير','network_fund',null,v_currency);

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (
    v_network.id,v_user_id,'FIRST_NETWORK_BOOTSTRAPPED','network',v_network.id,
    jsonb_build_object('currency_code',v_currency,'timezone',v_timezone)
  );

  return v_network;
end;
$$;

revoke execute on function public.bootstrap_first_network(text,text,text) from public, anon;
grant execute on function public.bootstrap_first_network(text,text,text) to authenticated;

commit;
