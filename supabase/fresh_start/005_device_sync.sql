-- LIVE NET fresh database: device identity and synchronization event feed
-- Depends only on 001_core_foundation.sql.
begin;

create table if not exists public.registered_devices (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  device_label text not null check (length(trim(device_label)) between 1 and 120),
  platform text not null check (platform in ('android','ios','web','desktop','other')),
  device_fingerprint text,
  status text not null default 'active' check (status in ('active','revoked')),
  last_seen_at timestamptz,
  created_at timestamptz not null default now(),
  unique (id, network_id)
);
create index if not exists registered_devices_user_idx on public.registered_devices(network_id, user_id, status);

create table if not exists public.sync_events (
  id bigint generated always as identity primary key,
  network_id uuid not null references public.networks(id) on delete cascade,
  device_id uuid not null,
  actor_user_id uuid not null references public.profiles(id),
  event_type text not null check (length(trim(event_type)) between 1 and 120),
  entity_type text not null check (length(trim(entity_type)) between 1 and 120),
  entity_id text not null check (length(trim(entity_id)) between 1 and 160),
  payload jsonb not null default '{}'::jsonb check (pg_column_size(payload) <= 65536),
  idempotency_key text not null check (length(trim(idempotency_key)) between 8 and 160),
  created_at timestamptz not null default now(),
  foreign key (device_id, network_id) references public.registered_devices(id, network_id),
  unique (network_id, idempotency_key)
);
create index if not exists sync_events_network_cursor_idx on public.sync_events(network_id, id);

create or replace function public.live_net_register_device(
  p_network_id uuid, p_device_label text, p_platform text, p_device_fingerprint text default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare v_device_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_member(p_network_id) then raise exception 'Active network membership required'; end if;
  if p_platform not in ('android','ios','web','desktop','other') then raise exception 'Unsupported platform'; end if;
  insert into public.registered_devices(network_id, user_id, device_label, platform, device_fingerprint, last_seen_at)
  values (p_network_id, auth.uid(), trim(p_device_label), p_platform, p_device_fingerprint, now())
  returning id into v_device_id;
  return v_device_id;
end; $$;

create or replace function public.live_net_publish_sync_event(
  p_network_id uuid, p_device_id uuid, p_event_type text, p_entity_type text,
  p_entity_id text, p_payload jsonb, p_idempotency_key text
) returns bigint language plpgsql security definer set search_path = '' as $$
declare v_event_id bigint;
begin
  if auth.uid() is null or not public.live_net_is_member(p_network_id) then raise exception 'Active network membership required'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid idempotency key'; end if;
  if not exists (select 1 from public.registered_devices d where d.id = p_device_id
      and d.network_id = p_network_id and d.user_id = auth.uid() and d.status = 'active') then
    raise exception 'Active device registration required';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_network_id::text || ':' || p_idempotency_key,0));
  select id into v_event_id from public.sync_events where network_id = p_network_id and idempotency_key = p_idempotency_key;
  if v_event_id is not null then
    if not exists (select 1 from public.sync_events where id = v_event_id
      and device_id = p_device_id and event_type = trim(p_event_type)
      and entity_type = trim(p_entity_type) and entity_id = trim(p_entity_id)
      and payload = coalesce(p_payload,'{}'::jsonb)) then
      raise exception 'Sync idempotency key was reused with different event details';
    end if;
    return v_event_id;
  end if;
  insert into public.sync_events(network_id, device_id, actor_user_id, event_type, entity_type, entity_id, payload, idempotency_key)
  values (p_network_id, p_device_id, auth.uid(), trim(p_event_type), trim(p_entity_type), trim(p_entity_id),
    coalesce(p_payload,'{}'::jsonb), p_idempotency_key) returning id into v_event_id;
  update public.registered_devices set last_seen_at = now() where id = p_device_id and network_id = p_network_id;
  return v_event_id;
end; $$;

create or replace function public.live_net_sync_events_since(p_network_id uuid, p_after_id bigint default 0, p_limit integer default 200)
returns setof public.sync_events language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not public.live_net_is_member(p_network_id) then raise exception 'Active network membership required'; end if;
  return query select e.* from public.sync_events e where e.network_id = p_network_id and e.id > greatest(p_after_id,0)
    order by e.id limit least(greatest(p_limit,1),500);
end; $$;

alter table public.registered_devices enable row level security;
alter table public.sync_events enable row level security;
create policy devices_read_member on public.registered_devices for select to authenticated using (public.live_net_is_member(network_id));
create policy sync_events_read_member on public.sync_events for select to authenticated using (public.live_net_is_member(network_id));

revoke all on function public.live_net_register_device(uuid,text,text,text) from public, anon;
revoke all on function public.live_net_publish_sync_event(uuid,uuid,text,text,text,jsonb,text) from public, anon;
revoke all on function public.live_net_sync_events_since(uuid,bigint,integer) from public, anon;
grant execute on function public.live_net_register_device(uuid,text,text,text) to authenticated;
grant execute on function public.live_net_publish_sync_event(uuid,uuid,text,text,text,jsonb,text) to authenticated;
grant execute on function public.live_net_sync_events_since(uuid,bigint,integer) to authenticated;
grant select on public.registered_devices, public.sync_events to authenticated;

create or replace function public.live_net_revoke_device(p_network_id uuid, p_device_id uuid)
returns void language plpgsql security definer set search_path = '' as $ln_revoke$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.live_net_is_admin(p_network_id) and not exists (
    select 1 from public.registered_devices d where d.id = p_device_id
      and d.network_id = p_network_id and d.user_id = auth.uid()
  ) then raise exception 'Not authorized to revoke this device'; end if;
  update public.registered_devices set status = 'revoked'
    where id = p_device_id and network_id = p_network_id and status = 'active';
end; $ln_revoke$;
revoke all on function public.live_net_revoke_device(uuid,uuid) from public, anon;
grant execute on function public.live_net_revoke_device(uuid,uuid) to authenticated;

-- Enable Postgres Changes for the sync feed when the standard Supabase publication exists.
do $ln_publication$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'sync_events'
     ) then
    execute 'alter publication supabase_realtime add table public.sync_events';
  end if;
end $ln_publication$;

commit;
