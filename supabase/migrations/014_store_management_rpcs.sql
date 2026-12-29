-- LIVE NET: idempotent administrator store creation and archival RPCs.
-- Local UUIDs are preserved so offline outbox replay can safely retry.
-- Apply after migrations 001-013 in the NEW Supabase project only.
begin;

create or replace function public.create_network_store(
  p_network_id uuid,
  p_store_id uuid,
  p_name text,
  p_contact_name text default '',
  p_phone text default ''
)
returns public.stores
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result public.stores;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_store_id is null then raise exception 'STORE_ID_REQUIRED'; end if;
  if length(trim(coalesce(p_name,''))) < 2 then raise exception 'STORE_NAME_REQUIRED'; end if;

  select * into v_result from public.stores
  where id = p_store_id and network_id = p_network_id;
  if found then return v_result; end if;

  insert into public.stores(
    id,network_id,name,contact_name,phone,created_by
  ) values (
    p_store_id,p_network_id,trim(p_name),trim(coalesce(p_contact_name,'')),
    trim(coalesce(p_phone,'')),(select auth.uid())
  ) returning * into v_result;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'STORE_CREATED','store',v_result.id,
          jsonb_build_object('name',v_result.name));
  return v_result;
end;
$$;

create or replace function public.archive_network_store(
  p_network_id uuid,
  p_store_id uuid
)
returns public.stores
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result public.stores;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;

  -- Make retries idempotent: only the first archive transition writes an audit row.
  update public.stores
  set is_active = false, archived_at = coalesce(archived_at,now())
  where id = p_store_id and network_id = p_network_id
    and (is_active or archived_at is null)
  returning * into v_result;

  if not found then
    select * into v_result from public.stores
    where id = p_store_id and network_id = p_network_id;
    if not found then raise exception 'STORE_NOT_FOUND'; end if;
    return v_result;
  end if;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'STORE_ARCHIVED','store',v_result.id,'{}'::jsonb);
  return v_result;
end;
$$;

revoke execute on function public.create_network_store(uuid,uuid,text,text,text) from public, anon;
revoke execute on function public.archive_network_store(uuid,uuid) from public, anon;
grant execute on function public.create_network_store(uuid,uuid,text,text,text) to authenticated;
grant execute on function public.archive_network_store(uuid,uuid) to authenticated;

commit;
