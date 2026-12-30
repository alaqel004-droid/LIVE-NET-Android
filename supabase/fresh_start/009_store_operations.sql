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
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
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
create policy store_orders_read_member on public.store_orders for select to authenticated using (public.live_net_is_member(network_id));
grant select on public.store_access_requests, public.store_orders to authenticated;

create or replace function public.live_net_create_store(
  p_network_id uuid, p_store_id uuid, p_name text, p_contact_name text default null, p_phone text default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_create_store$
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  if p_name is null or length(trim(p_name)) not between 1 and 120 then raise exception 'Invalid store name'; end if;
  insert into public.stores(id,network_id,name,contact_name,phone)
    values (coalesce(p_store_id,gen_random_uuid()),p_network_id,trim(p_name),nullif(trim(p_contact_name),''),nullif(trim(p_phone),''))
    on conflict (id) do update set name=excluded.name,contact_name=excluded.contact_name,phone=excluded.phone,status='active'
    returning id into p_store_id;
  return p_store_id;
end; $ln_create_store$;

create or replace function public.live_net_archive_store(p_network_id uuid,p_store_id uuid)
returns void language plpgsql security definer set search_path = '' as $ln_archive_store$
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then raise exception 'Network administrator permission required'; end if;
  update public.stores set status='archived' where id=p_store_id and network_id=p_network_id;
  if not found then raise exception 'Store not found'; end if;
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
    rejection_reason=case when p_approve then null else nullif(trim(p_rejection_reason),'') end, reviewed_by=auth.uid(),reviewed_at=now()
    where id=p_order_id and status='pending';
  if not found then raise exception 'Only pending orders can be reviewed'; end if;
end; $ln_review_order$;

revoke all on function public.live_net_create_store(uuid,uuid,text,text,text) from public,anon;
revoke all on function public.live_net_archive_store(uuid,uuid) from public,anon;
revoke all on function public.live_net_submit_store_order(uuid,text,text,integer,numeric) from public,anon;
revoke all on function public.live_net_review_store_order(uuid,boolean,text) from public,anon;
grant execute on function public.live_net_create_store(uuid,uuid,text,text,text) to authenticated;
grant execute on function public.live_net_archive_store(uuid,uuid) to authenticated;
grant execute on function public.live_net_submit_store_order(uuid,text,text,integer,numeric) to authenticated;
grant execute on function public.live_net_review_store_order(uuid,boolean,text) to authenticated;

commit;