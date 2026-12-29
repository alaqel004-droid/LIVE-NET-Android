-- LIVE NET: controlled application workflows and RPC-only business writes.
-- Apply after 001_initial_schema.sql in the NEW Supabase project only.
begin;

-- A profile administrator can only see profiles sharing a network with them.
drop policy if exists profiles_read_self_or_admin on public.user_profiles;
create policy profiles_read_self_or_network_admin on public.user_profiles
for select to authenticated
using (
  user_id = (select auth.uid())
  or exists (
    select 1
    from public.network_members mine
    join public.network_members target on target.network_id = mine.network_id
    where mine.user_id = (select auth.uid())
      and mine.member_role = 'admin'
      and target.user_id = user_profiles.user_id
  )
);

-- Prevent multiple pending applications by the same account for the same network.
create unique index if not exists one_pending_store_application_per_user
on public.store_applications(network_id, applicant_user_id)
where status = 'PENDING';

create index if not exists store_applications_review_queue_idx
on public.store_applications(network_id, created_at desc)
where status = 'PENDING';

-- Submit a store application without trusting client-supplied applicant identity.
create or replace function public.submit_store_application(
  p_network_id uuid,
  p_store_name text,
  p_contact_name text default '',
  p_phone text default ''
)
returns public.store_applications
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := (select auth.uid());
  v_result public.store_applications;
begin
  if v_user_id is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if not exists (select 1 from public.networks n where n.id = p_network_id and n.is_active) then
    raise exception 'NETWORK_NOT_AVAILABLE';
  end if;
  if length(trim(coalesce(p_store_name,''))) < 2 then raise exception 'STORE_NAME_REQUIRED'; end if;
  if exists (
    select 1 from public.store_applications a
    where a.network_id = p_network_id and a.applicant_user_id = v_user_id
      and a.status = 'PENDING'
  ) then raise exception 'APPLICATION_ALREADY_PENDING'; end if;

  insert into public.store_applications(
    network_id, applicant_user_id, store_name, contact_name, phone
  ) values (
    p_network_id, v_user_id, trim(p_store_name),
    trim(coalesce(p_contact_name,'')), trim(coalesce(p_phone,''))
  ) returning * into v_result;

  return v_result;
end;
$$;

-- Review a store application. Approval creates the store and its owner membership
-- atomically; rejection requires a reason. Only a network administrator may review.
create or replace function public.review_store_application(
  p_application_id uuid,
  p_approve boolean,
  p_review_note text default null
)
returns public.store_applications
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_app public.store_applications;
  v_store_id uuid;
begin
  select * into v_app
  from public.store_applications
  where id = p_application_id
  for update;

  if not found then raise exception 'APPLICATION_NOT_FOUND'; end if;
  if not public.is_network_admin(v_app.network_id) then raise exception 'NOT_AUTHORIZED'; end if;
  if v_app.status <> 'PENDING' then raise exception 'APPLICATION_ALREADY_REVIEWED'; end if;
  if not p_approve and length(trim(coalesce(p_review_note,''))) = 0 then
    raise exception 'REJECTION_REASON_REQUIRED';
  end if;

  if p_approve then
    insert into public.stores(
      network_id, name, contact_name, phone, created_by
    ) values (
      v_app.network_id, v_app.store_name, v_app.contact_name,
      v_app.phone, (select auth.uid())
    ) returning id into v_store_id;

    insert into public.store_members(store_id, user_id, member_role)
    values (v_store_id, v_app.applicant_user_id, 'owner');

    update public.user_profiles
    set role = 'store_user', updated_at = now()
    where user_id = v_app.applicant_user_id
      and role = 'pending';
  end if;

  update public.store_applications
  set status = case when p_approve then 'APPROVED' else 'REJECTED' end,
      review_note = case when p_approve then null else trim(p_review_note) end,
      reviewed_by = (select auth.uid()),
      reviewed_at = now()
  where id = p_application_id
  returning * into v_app;

  insert into public.audit_log(
    network_id, actor_user_id, action, entity_type, entity_id, details
  ) values (
    v_app.network_id, (select auth.uid()),
    case when p_approve then 'STORE_APPLICATION_APPROVED' else 'STORE_APPLICATION_REJECTED' end,
    'store_application', v_app.id,
    jsonb_build_object('store_id', v_store_id, 'note', v_app.review_note)
  );

  return v_app;
end;
$$;

-- Store users can submit orders only for stores to which they belong.
create or replace function public.submit_store_order(
  p_store_id uuid,
  p_item_description text,
  p_quantity integer,
  p_total_minor bigint default 0
)
returns public.orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network_id uuid;
  v_result public.orders;
  v_user_id uuid := (select auth.uid());
begin
  if v_user_id is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'INVALID_QUANTITY'; end if;
  if p_total_minor is null or p_total_minor < 0 then raise exception 'INVALID_TOTAL'; end if;
  if length(trim(coalesce(p_item_description,''))) < 1 then raise exception 'ITEM_DESCRIPTION_REQUIRED'; end if;

  select s.network_id into v_network_id
  from public.stores s
  where s.id = p_store_id and s.is_active and s.archived_at is null;

  if v_network_id is null then raise exception 'STORE_NOT_AVAILABLE'; end if;
  if not public.is_store_member(p_store_id) then raise exception 'NOT_AUTHORIZED'; end if;

  insert into public.orders(
    network_id, store_id, created_by, item_description, quantity, total_minor
  ) values (
    v_network_id, p_store_id, v_user_id, trim(p_item_description), p_quantity, p_total_minor
  ) returning * into v_result;

  insert into public.audit_log(
    network_id, actor_user_id, action, entity_type, entity_id, details
  ) values (
    v_network_id, v_user_id, 'ORDER_SUBMITTED', 'order', v_result.id,
    jsonb_build_object('quantity', p_quantity, 'total_minor', p_total_minor)
  );

  return v_result;
end;
$$;

-- Remove direct client write paths. All privileged operations go through validated RPCs.
revoke insert, update, delete on public.store_applications from authenticated;
revoke insert, update, delete on public.orders from authenticated;
revoke insert, update, delete on public.stores, public.store_members from authenticated;
revoke insert, update, delete on public.user_profiles from authenticated;

-- SECURITY DEFINER functions must not remain executable by PUBLIC/anon.
revoke execute on all functions in schema public from public, anon;
grant execute on function public.is_network_member(uuid) to authenticated;
grant execute on function public.is_network_admin(uuid) to authenticated;
grant execute on function public.is_store_member(uuid) to authenticated;
grant execute on function public.review_store_order(uuid,boolean,text) to authenticated;
grant execute on function public.submit_store_application(uuid,text,text,text) to authenticated;
grant execute on function public.review_store_application(uuid,boolean,text) to authenticated;
grant execute on function public.submit_store_order(uuid,text,integer,bigint) to authenticated;

commit;
