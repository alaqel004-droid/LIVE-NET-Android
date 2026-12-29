-- LIVE NET migration 024: idempotent internal financial transfers.
begin;

create table if not exists public.financial_transfer_requests (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete restrict,
  client_transfer_id uuid not null,
  source_account_id uuid not null references public.financial_accounts(id) on delete restrict,
  destination_account_id uuid not null references public.financial_accounts(id) on delete restrict,
  amount_minor bigint not null check (amount_minor > 0),
  description text not null,
  out_entry_id uuid not null references public.financial_entries(id) on delete restrict,
  in_entry_id uuid not null references public.financial_entries(id) on delete restrict,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (network_id,client_transfer_id)
);

alter table public.financial_transfer_requests enable row level security;
drop policy if exists financial_transfer_requests_admin_read on public.financial_transfer_requests;
create policy financial_transfer_requests_admin_read
on public.financial_transfer_requests for select to authenticated
using (public.is_network_admin(network_id));
grant select on public.financial_transfer_requests to authenticated;

create or replace function public.post_financial_transfer_idempotent(
  p_source_account_id uuid,
  p_destination_account_id uuid,
  p_amount_minor bigint,
  p_description text,
  p_client_transfer_id uuid
)
returns table(out_entry_id uuid,in_entry_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_network_id uuid;
  v_existing public.financial_transfer_requests;
  v_out_id uuid;
  v_in_id uuid;
  v_description text := trim(coalesce(p_description,''));
begin
  if (select auth.uid()) is null then raise exception 'AUTHENTICATION_REQUIRED'; end if;
  if p_client_transfer_id is null then raise exception 'CLIENT_TRANSFER_ID_REQUIRED'; end if;
  if p_amount_minor is null or p_amount_minor <= 0 then raise exception 'INVALID_AMOUNT'; end if;
  if p_source_account_id = p_destination_account_id then raise exception 'SAME_ACCOUNT_TRANSFER'; end if;

  select network_id into v_network_id
  from public.financial_accounts where id = p_source_account_id;
  if not found then raise exception 'SOURCE_ACCOUNT_NOT_FOUND'; end if;
  if not public.is_network_admin(v_network_id) then raise exception 'NOT_AUTHORIZED'; end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_network_id::text || ':' || p_client_transfer_id::text, 0)
  );

  select * into v_existing
  from public.financial_transfer_requests
  where network_id = v_network_id and client_transfer_id = p_client_transfer_id;
  if found then
    if v_existing.created_by <> (select auth.uid())
       or v_existing.source_account_id <> p_source_account_id
       or v_existing.destination_account_id <> p_destination_account_id
       or v_existing.amount_minor <> p_amount_minor
       or v_existing.description <> v_description then
      raise exception 'CLIENT_TRANSFER_ID_CONFLICT';
    end if;
    return query select v_existing.out_entry_id,v_existing.in_entry_id;
    return;
  end if;

  select t.out_entry_id,t.in_entry_id into v_out_id,v_in_id
  from public.post_financial_transfer(
    p_source_account_id,p_destination_account_id,p_amount_minor,v_description
  ) t;

  insert into public.financial_transfer_requests(
    network_id,client_transfer_id,source_account_id,destination_account_id,
    amount_minor,description,out_entry_id,in_entry_id,created_by
  ) values (
    v_network_id,p_client_transfer_id,p_source_account_id,p_destination_account_id,
    p_amount_minor,v_description,v_out_id,v_in_id,(select auth.uid())
  );

  return query select v_out_id,v_in_id;
end;
$$;

revoke execute on function public.post_financial_transfer_idempotent(uuid,uuid,bigint,text,uuid) from public, anon;
grant execute on function public.post_financial_transfer_idempotent(uuid,uuid,bigint,text,uuid) to authenticated;

commit;
