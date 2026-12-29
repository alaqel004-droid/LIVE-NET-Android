-- LIVE NET migration 022: controlled network-user onboarding and access changes.
begin;

create or replace function public.approve_network_user(
  p_network_id uuid,
  p_user_id uuid,
  p_member_role text
)
returns public.network_members
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result public.network_members;
  v_profile public.user_profiles;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_member_role is null or p_member_role not in ('operator','viewer') then raise exception 'INVALID_MEMBER_ROLE'; end if;

  select * into v_profile
  from public.user_profiles
  where user_id = p_user_id
  for update;
  if not found then raise exception 'USER_PROFILE_NOT_FOUND'; end if;
  if not v_profile.is_active or v_profile.role <> 'pending' then
    raise exception 'USER_NOT_PENDING';
  end if;
  if exists (select 1 from public.network_members where user_id = p_user_id) then
    raise exception 'USER_ALREADY_HAS_NETWORK_MEMBERSHIP';
  end if;

  insert into public.network_members(network_id,user_id,member_role)
  values (p_network_id,p_user_id,p_member_role)
  returning * into v_result;

  update public.user_profiles
  set role = p_member_role, is_active = true, updated_at = now()
  where user_id = p_user_id;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'NETWORK_USER_APPROVED','user_profile',p_user_id,
          jsonb_build_object('member_role',p_member_role));
  return v_result;
end;
$$;

create or replace function public.update_network_user_role(
  p_network_id uuid,
  p_user_id uuid,
  p_member_role text
)
returns public.network_members
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result public.network_members;
  v_old_role text;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_user_id = (select auth.uid()) then raise exception 'CANNOT_CHANGE_OWN_ROLE'; end if;
  if p_member_role is null or p_member_role not in ('operator','viewer') then raise exception 'INVALID_MEMBER_ROLE'; end if;

  select member_role into v_old_role
  from public.network_members
  where network_id = p_network_id and user_id = p_user_id
  for update;
  if not found then raise exception 'NETWORK_USER_NOT_FOUND'; end if;
  if v_old_role = 'admin' then raise exception 'ADMIN_ROLE_CHANGE_NOT_ALLOWED'; end if;

  update public.network_members
  set member_role = p_member_role
  where network_id = p_network_id and user_id = p_user_id
  returning * into v_result;

  update public.user_profiles
  set role = p_member_role, updated_at = now()
  where user_id = p_user_id;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'NETWORK_USER_ROLE_CHANGED','user_profile',p_user_id,
          jsonb_build_object('old_role',v_old_role,'new_role',p_member_role));
  return v_result;
end;
$$;

create or replace function public.deactivate_network_user(
  p_network_id uuid,
  p_user_id uuid,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text;
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not public.is_network_admin(p_network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if p_user_id = (select auth.uid()) then raise exception 'CANNOT_DEACTIVATE_SELF'; end if;
  if length(trim(coalesce(p_reason,''))) < 3 then raise exception 'DEACTIVATION_REASON_REQUIRED'; end if;

  select member_role into v_role
  from public.network_members
  where network_id = p_network_id and user_id = p_user_id
  for update;
  if not found then raise exception 'NETWORK_USER_NOT_FOUND'; end if;
  if v_role = 'admin' then raise exception 'ADMIN_DEACTIVATION_NOT_ALLOWED'; end if;

  update public.user_profiles
  set is_active = false, updated_at = now()
  where user_id = p_user_id;

  insert into public.audit_log(network_id,actor_user_id,action,entity_type,entity_id,details)
  values (p_network_id,(select auth.uid()),'NETWORK_USER_DEACTIVATED','user_profile',p_user_id,
          jsonb_build_object('reason',trim(p_reason)));
  return true;
end;
$$;

revoke execute on function public.approve_network_user(uuid,uuid,text) from public, anon;
revoke execute on function public.update_network_user_role(uuid,uuid,text) from public, anon;
revoke execute on function public.deactivate_network_user(uuid,uuid,text) from public, anon;
grant execute on function public.approve_network_user(uuid,uuid,text) to authenticated;
grant execute on function public.update_network_user_role(uuid,uuid,text) to authenticated;
grant execute on function public.deactivate_network_user(uuid,uuid,text) to authenticated;

commit;
