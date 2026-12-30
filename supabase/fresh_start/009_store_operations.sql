-- LIVE NET fresh schema: store metadata, store access requests and store orders.
-- Depends on 001 through 008. No legacy schema objects are used.
begin;

alter table public.stores add column if not exists contact_name text;
alter table public.stores add column if not exists phone text;

create table if not exists public.store_access_requests (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  applicant_user_id uuid not null references public.profiles(id) on delete cascade,
  store_name text not null check (length(trim(store_name)) between 1 and 120),
  contact_name text, phone text,
  status text not null default 'pending' check (status in ('pending','approved','rejected','cancelled')),
  review_note text, reviewed_by uuid references public.profiles(id), reviewed_at timestamptz,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create unique index if not exists store_access_requests_one_pending_uq on public.store_access_requests(network_id,applicant_user_id) where status='pending';
create index if not exists store_access_requests_network_idx on public.store_access_requests(network_id,status,created_at);

create table if not exists public.store_orders (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  store_id uuid not null,
  item_description text not null check (length(trim(item_description)) between 1 and 500),
  quantity integer not null check (quantity > 0),
  total_amount numeric(18,2) not null check (total_amount >= 0),
  status text not null default 'pending' check (status in ('pending','approved','rejected','cancelled')),
  rejection_reason text, client_request_id text not null,
  created_by uuid not null references public.profiles(id),
  reviewed_by uuid references public.profiles(id), reviewed_at timestamptz,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  foreign key (store_id,network_id) references public.stores(id,network_id),
  unique (network_id,client_request_id), unique (id,network_id)
);
create index if not exists store_orders_network_time_idx on public.store_orders(network_id,created_at desc);
create index if not exists store_orders_store_time_idx on public.store_orders(store_id,created_at desc);

alter table public.store_access_requests enable row level security;
alter table public.store_orders enable row level security;
create policy store_access_requests_read_self_or_admin on public.store_access_requests for select to authenticated
  using (applicant_user_id = auth.uid() or public.live_net_is_admin(network_id));
create policy profiles_read_network_admin on public.profiles for select to authenticated
  using (
    exists(select 1 from public.network_memberships m where m.user_id=profiles.id and public.live_net_is_admin(m.network_id))
    or exists(select 1 from public.store_access_requests r where r.applicant_user_id=profiles.id and public.live_net_is_admin(r.network_id))
  );
create policy store_orders_read_member on public.store_orders for select to authenticated using (public.live_net_is_member(network_id));
grant select on public.store_access_requests, public.store_orders to authenticated;

create or replace function public.live_net_create_store(
  p_network_id uuid, p_store_id uuid, p_name text, p_contact_name text default null, p_phone text default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_create_store$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_name is null or length(trim(p_name)) not between 1 and 120 then raise exception 'Invalid store name'; end if;
  insert into public.stores(id,network_id,name,contact_name,phone)
    values (coalesce(p_store_id,public.gen_random_uuid()),p_network_id,trim(p_name),nullif(trim(p_contact_name),''),nullif(trim(p_phone),''))
    on conflict (id) do update set name=excluded.name,contact_name=excluded.contact_name,phone=excluded.phone,status='active'
      where public.stores.network_id=excluded.network_id
    returning id into v_id;
  if v_id is null then raise exception 'Store id already belongs to another network'; end if;
  return v_id;
end; $ln_create_store$;

create or replace function public.live_net_archive_store(p_network_id uuid,p_store_id uuid)
returns void language plpgsql security definer set search_path = '' as $ln_archive_store$
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  update public.stores set status='archived' where id=p_store_id and network_id=p_network_id;
  if not found then raise exception 'Store not found'; end if;
  update public.store_memberships set status='suspended' where store_id=p_store_id and status='active';
end; $ln_archive_store$;

create or replace function public.live_net_submit_store_order(
  p_store_id uuid,p_client_request_id text,p_item_description text,p_quantity integer,p_total_amount numeric
) returns uuid language plpgsql security definer set search_path = '' as $ln_submit_order$
declare v_network_id uuid; v_id uuid; v_role text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select network_id into v_network_id from public.stores where id=p_store_id and status='active';
  if v_network_id is null then raise exception 'Active store not found'; end if;
  select role into v_role from public.network_memberships where network_id=v_network_id and user_id=auth.uid() and status='active';
  if v_role is null or (v_role not in ('owner','admin') and not exists (select 1 from public.store_memberships where store_id=p_store_id and user_id=auth.uid() and status='active' and role in ('manager','operator'))) then raise exception 'Not authorized for this store'; end if;
  if p_client_request_id is null or length(trim(p_client_request_id)) not between 8 and 160 then raise exception 'Invalid request id'; end if;
  if p_quantity is null or p_quantity<=0 or p_total_amount is null or p_total_amount<0 then raise exception 'Invalid order quantity or amount'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_network_id::text||':'||p_client_request_id,0));
  select id into v_id from public.store_orders where network_id=v_network_id and client_request_id=p_client_request_id;
  if v_id is not null then
    if not exists(select 1 from public.store_orders where id=v_id and store_id=p_store_id and item_description=trim(p_item_description) and quantity=p_quantity and total_amount=p_total_amount) then raise exception 'Order request id reused with different details'; end if;
    return v_id;
  end if;
  insert into public.store_orders(network_id,store_id,item_description,quantity,total_amount,client_request_id,created_by)
    values(v_network_id,p_store_id,trim(p_item_description),p_quantity,p_total_amount,p_client_request_id,auth.uid()) returning id into v_id;
  return v_id;
end; $ln_submit_order$;

create or replace function public.live_net_review_store_order(p_order_id uuid,p_approve boolean,p_rejection_reason text default null)
returns void language plpgsql security definer set search_path = '' as $ln_review_order$
declare v_network_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select network_id into v_network_id from public.store_orders where id=p_order_id for update;
  if v_network_id is null then raise exception 'Order not found'; end if;
  if not public.live_net_is_admin(v_network_id) then raise exception 'Network administrator permission required'; end if;
  update public.store_orders set status=case when p_approve then 'approved' else 'rejected' end,
    rejection_reason=case when p_approve then null else nullif(trim(p_rejection_reason),'') end, reviewed_by=auth.uid(),reviewed_at=now(),updated_at=now()
    where id=p_order_id and status='pending';
  if not found then raise exception 'Only pending orders can be reviewed'; end if;
end; $ln_review_order$;

create or replace function public.live_net_list_joinable_networks()
returns table(network_id uuid,network_name text,currency_code char(3))
language sql stable security definer set search_path = '' as $ln_joinable$
  select n.id,n.name,n.currency_code from public.networks n
  where n.status='active' and auth.uid() is not null
    and not exists(select 1 from public.network_memberships m where m.network_id=n.id and m.user_id=auth.uid() and m.status='active')
  order by n.created_at desc;
 $ln_joinable$;

create or replace function public.live_net_submit_store_access_request(
  p_network_id uuid,p_store_name text,p_contact_name text,p_phone text
) returns uuid language plpgsql security definer set search_path = '' as $ln_submit_access$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not exists(select 1 from public.networks where id=p_network_id and status='active') then raise exception 'Active network not found'; end if;
  if exists(select 1 from public.network_memberships where network_id=p_network_id and user_id=auth.uid() and status='active') then raise exception 'User is already a network member'; end if;
  if p_store_name is null or length(trim(p_store_name)) not between 1 and 120 then raise exception 'Invalid store name'; end if;
  insert into public.store_access_requests(network_id,applicant_user_id,store_name,contact_name,phone)
    values(p_network_id,auth.uid(),trim(p_store_name),nullif(trim(p_contact_name),''),nullif(trim(p_phone),''))
    returning id into v_id;
  return v_id;
end; $ln_submit_access$;

create or replace function public.live_net_review_store_access_request(p_request_id uuid,p_approve boolean,p_review_note text default null)
returns uuid language plpgsql security definer set search_path = '' as $ln_review_access$
declare v_req public.store_access_requests%rowtype; v_store_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select * into v_req from public.store_access_requests where id=p_request_id for update;
  if not found then raise exception 'Store access request not found'; end if;
  if not public.live_net_is_admin(v_req.network_id) then raise exception 'Network administrator permission required'; end if;
  if v_req.status<>'pending' then raise exception 'Only pending requests can be reviewed'; end if;
  if exists(select 1 from public.network_memberships where network_id=v_req.network_id and user_id=v_req.applicant_user_id and role in ('owner','admin')) then raise exception 'Owner or administrator membership cannot be replaced by an access request'; end if;
  if p_approve then
    insert into public.stores(network_id,name,contact_name,phone) values(v_req.network_id,v_req.store_name,v_req.contact_name,v_req.phone) returning id into v_store_id;
    insert into public.network_memberships(network_id,user_id,role,status) values(v_req.network_id,v_req.applicant_user_id,'operator','active')
      on conflict(network_id,user_id) do update set role='operator',status='active';
    insert into public.store_memberships(store_id,user_id,role,status) values(v_store_id,v_req.applicant_user_id,'manager','active')
      on conflict(store_id,user_id) do update set role='manager',status='active';
  end if;
  update public.store_access_requests set status=case when p_approve then 'approved' else 'rejected' end,
    review_note=nullif(trim(p_review_note),''),reviewed_by=auth.uid(),reviewed_at=now(),updated_at=now() where id=p_request_id;
  return v_store_id;
end; $ln_review_access$;

revoke all on function public.live_net_list_joinable_networks() from public,anon;
revoke all on function public.live_net_submit_store_access_request(uuid,text,text,text) from public,anon;
revoke all on function public.live_net_review_store_access_request(uuid,boolean,text) from public,anon;
grant execute on function public.live_net_list_joinable_networks() to authenticated;
grant execute on function public.live_net_submit_store_access_request(uuid,text,text,text) to authenticated;
grant execute on function public.live_net_review_store_access_request(uuid,boolean,text) to authenticated;

create or replace function public.live_net_set_network_member_status(p_network_id uuid,p_user_id uuid,p_status text)
returns void language plpgsql security definer set search_path = '' as $ln_member_status$
declare v_actor_role text; v_target_role text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select role into v_actor_role from public.network_memberships where network_id=p_network_id and user_id=auth.uid() and status='active';
  select role into v_target_role from public.network_memberships where network_id=p_network_id and user_id=p_user_id;
  if v_actor_role not in ('owner','admin') or v_actor_role is null then raise exception 'Network administrator permission required'; end if;
  if v_target_role is null then raise exception 'Network member not found'; end if;
  if v_target_role='owner' then raise exception 'Owner membership cannot be suspended'; end if;
  if v_target_role='admin' and v_actor_role<>'owner' then raise exception 'Only the owner can suspend an administrator'; end if;
  if p_status not in ('active','suspended') then raise exception 'Unsupported membership status'; end if;
  update public.network_memberships set status=p_status where network_id=p_network_id and user_id=p_user_id;
end; $ln_member_status$;
create or replace function public.live_net_review_store_access_request_as_role(
  p_request_id uuid,p_approve boolean,p_role text default 'operator',p_review_note text default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_review_access_role$
declare v_req public.store_access_requests%rowtype;v_store_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_role not in ('operator','viewer') then raise exception 'Unsupported applicant role'; end if;
  select * into v_req from public.store_access_requests where id=p_request_id for update;
  if not found then raise exception 'Store access request not found'; end if;
  if not public.live_net_is_admin(v_req.network_id) then raise exception 'Network administrator permission required'; end if;
  if v_req.status<>'pending' then raise exception 'Only pending requests can be reviewed'; end if;
  if exists(select 1 from public.network_memberships where network_id=v_req.network_id and user_id=v_req.applicant_user_id and role in ('owner','admin')) then raise exception 'Owner or administrator membership cannot be replaced by an access request'; end if;
  if p_approve then
    if p_role='operator' then
      insert into public.stores(network_id,name,contact_name,phone) values(v_req.network_id,v_req.store_name,v_req.contact_name,v_req.phone) returning id into v_store_id;
    end if;
    insert into public.network_memberships(network_id,user_id,role,status) values(v_req.network_id,v_req.applicant_user_id,p_role,'active')
      on conflict(network_id,user_id) do update set role=excluded.role,status='active';
    if v_store_id is not null then
      insert into public.store_memberships(store_id,user_id,role,status) values(v_store_id,v_req.applicant_user_id,'manager','active')
        on conflict(store_id,user_id) do update set role='manager',status='active';
    end if;
  end if;
  update public.store_access_requests set status=case when p_approve then 'approved' else 'rejected' end,
    review_note=nullif(trim(p_review_note),''),reviewed_by=auth.uid(),reviewed_at=now(),updated_at=now() where id=p_request_id;
  return v_store_id;
end; $ln_review_access_role$;

create or replace function public.live_net_approve_network_access_request(p_network_id uuid,p_user_id uuid,p_role text)
returns uuid language plpgsql security definer set search_path = '' as $ln_approve_network_access$
declare v_request_id uuid;
begin
  if not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  select id into v_request_id from public.store_access_requests where network_id=p_network_id and applicant_user_id=p_user_id and status='pending' order by created_at desc limit 1;
  if v_request_id is null then raise exception 'Pending access request not found'; end if;
  return public.live_net_review_store_access_request_as_role(v_request_id,true,p_role,null);
end; $ln_approve_network_access$;

revoke all on function public.live_net_review_store_access_request_as_role(uuid,boolean,text,text) from public,anon;
revoke all on function public.live_net_approve_network_access_request(uuid,uuid,text) from public,anon;
grant execute on function public.live_net_review_store_access_request_as_role(uuid,boolean,text,text) to authenticated;
grant execute on function public.live_net_approve_network_access_request(uuid,uuid,text) to authenticated;

revoke all on function public.live_net_set_network_member_status(uuid,uuid,text) from public,anon;
grant execute on function public.live_net_set_network_member_status(uuid,uuid,text) to authenticated;

revoke all on function public.live_net_create_store(uuid,uuid,text,text,text) from public,anon;
revoke all on function public.live_net_archive_store(uuid,uuid) from public,anon;
revoke all on function public.live_net_submit_store_order(uuid,text,text,integer,numeric) from public,anon;
revoke all on function public.live_net_review_store_order(uuid,boolean,text) from public,anon;
grant execute on function public.live_net_create_store(uuid,uuid,text,text,text) to authenticated;
grant execute on function public.live_net_archive_store(uuid,uuid) to authenticated;
grant execute on function public.live_net_submit_store_order(uuid,text,text,integer,numeric) to authenticated;
grant execute on function public.live_net_review_store_order(uuid,boolean,text) to authenticated;

commit;