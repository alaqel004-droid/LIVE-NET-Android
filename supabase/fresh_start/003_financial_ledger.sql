-- LIVE NET fresh database: immutable double-entry financial ledger
-- Depends only on 001_core_foundation.sql.
begin;

create table if not exists public.financial_transactions (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  transaction_type text not null check (transaction_type in ('income','expense','transfer','contribution','withdrawal','maintenance_allocation','opening_balance','adjustment')),
  description text not null check (length(trim(description)) between 1 and 500),
  reference text,
  idempotency_key text not null check (length(trim(idempotency_key)) between 8 and 160),
  occurred_at timestamptz not null default now(),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  unique (network_id, idempotency_key),
  unique (id, network_id)
);

create table if not exists public.financial_postings (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  transaction_id uuid not null,
  account_id uuid not null references public.financial_accounts(id),
  debit_amount numeric(18,2) not null default 0 check (debit_amount >= 0),
  credit_amount numeric(18,2) not null default 0 check (credit_amount >= 0),
  created_at timestamptz not null default now(),
  foreign key (transaction_id, network_id) references public.financial_transactions(id, network_id) on delete cascade,
  check ((debit_amount > 0 and credit_amount = 0) or (credit_amount > 0 and debit_amount = 0))
);
create index if not exists financial_transactions_network_time_idx
  on public.financial_transactions(network_id, occurred_at desc);
create index if not exists financial_postings_account_idx
  on public.financial_postings(account_id, created_at);

create or replace function public.live_net_create_financial_account(
  p_network_id uuid, p_account_type text, p_name text, p_owner_user_id uuid default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if auth.uid() is null or not public.live_net_is_admin(p_network_id) then
    raise exception 'Network administrator permission required';
  end if;
  if p_account_type not in ('network','maintenance','personal','operational') then
    raise exception 'Unsupported financial account type';
  end if;
  if p_account_type = 'personal' and p_owner_user_id is null then
    raise exception 'Personal account owner is required';
  elsif p_account_type <> 'personal' and p_owner_user_id is not null then
    raise exception 'Only personal accounts may have a personal owner';
  end if;
  if p_owner_user_id is not null and not exists (select 1 from public.network_memberships
      where network_id = p_network_id and user_id = p_owner_user_id and status = 'active') then
    raise exception 'Personal account owner must be an active network member';
  end if;
  insert into public.financial_accounts(network_id, account_type, name, owner_user_id)
  values (p_network_id, p_account_type, trim(p_name), p_owner_user_id) returning id into v_id;
  return v_id;
end; $$;

create or replace function public.live_net_post_financial_transaction(
  p_network_id uuid, p_transaction_type text, p_description text,
  p_idempotency_key text, p_lines jsonb, p_reference text default null,
  p_occurred_at timestamptz default now()
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_transaction_id uuid;
  v_debits numeric(18,2);
  v_credits numeric(18,2);
  v_count integer;
begin
  if auth.uid() is null or not public.live_net_is_member(p_network_id) then
    raise exception 'Active network membership required';
  end if;
  if not public.live_net_is_admin(p_network_id) and not exists (
    select 1 from public.network_memberships where network_id = p_network_id
      and user_id = auth.uid() and status = 'active' and role = 'operator'
  ) then raise exception 'Not authorized to post financial transactions'; end if;
  if p_transaction_type not in ('income','expense','transfer','contribution','withdrawal','maintenance_allocation','opening_balance','adjustment') then
    raise exception 'Unsupported transaction type';
  end if;
  if jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) < 2 then
    raise exception 'At least two financial postings are required';
  end if;
  if exists (select 1 from jsonb_array_elements(p_lines) x
      where (x->>'account_id') is null or (x->>'debit') is null or (x->>'credit') is null
         or (x->>'debit') !~ '^[0-9]+(\.[0-9]{1,2})?$'
         or (x->>'credit') !~ '^[0-9]+(\.[0-9]{1,2})?$') then
    raise exception 'Invalid financial posting line';
  end if;
  if exists (select 1 from jsonb_array_elements(p_lines) x
      where ((x->>'debit')::numeric > 0 and (x->>'credit')::numeric > 0)
         or ((x->>'debit')::numeric = 0 and (x->>'credit')::numeric = 0)) then
    raise exception 'Each posting must contain either a debit or a credit';
  end if;
  select count(*), coalesce(sum((x->>'debit')::numeric),0), coalesce(sum((x->>'credit')::numeric),0)
    into v_count, v_debits, v_credits from jsonb_array_elements(p_lines) x;
  if v_debits <= 0 or v_debits <> v_credits then
    raise exception 'Financial transaction is not balanced';
  end if;
  if exists (select 1 from jsonb_array_elements(p_lines) x
      left join public.financial_accounts a on a.id = (x->>'account_id')::uuid
      where a.id is null or a.network_id <> p_network_id or not a.is_active) then
    raise exception 'One or more financial accounts are invalid or inactive';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_network_id::text || ':' || p_idempotency_key, 0));
  select id into v_transaction_id from public.financial_transactions
    where network_id = p_network_id and idempotency_key = p_idempotency_key;
  if v_transaction_id is not null then
    if not exists (select 1 from public.financial_transactions t where t.id = v_transaction_id
      and t.transaction_type = p_transaction_type and t.description = trim(p_description)
      and t.reference is not distinct from p_reference) then
      raise exception 'Financial idempotency key was reused with different transaction details';
    end if;
    if (select count(*) from public.financial_postings where transaction_id = v_transaction_id) <> jsonb_array_length(p_lines)
       or exists (
         select account_id, debit_amount, credit_amount from public.financial_postings where transaction_id = v_transaction_id
         except
         select (x->>'account_id')::uuid, (x->>'debit')::numeric(18,2), (x->>'credit')::numeric(18,2)
           from jsonb_array_elements(p_lines) x
       ) or exists (
         select (x->>'account_id')::uuid, (x->>'debit')::numeric(18,2), (x->>'credit')::numeric(18,2)
           from jsonb_array_elements(p_lines) x
         except
         select account_id, debit_amount, credit_amount from public.financial_postings where transaction_id = v_transaction_id
       ) then
      raise exception 'Financial idempotency key was reused with different posting lines';
    end if;
    return v_transaction_id;
  end if;
  insert into public.financial_transactions(network_id, transaction_type, description, reference,
    idempotency_key, occurred_at, created_by)
  values (p_network_id, p_transaction_type, trim(p_description), p_reference,
    p_idempotency_key, coalesce(p_occurred_at, now()), auth.uid())
  returning id into v_transaction_id;
  insert into public.financial_postings(network_id, transaction_id, account_id, debit_amount, credit_amount)
  select p_network_id, v_transaction_id, (x->>'account_id')::uuid,
    (x->>'debit')::numeric(18,2), (x->>'credit')::numeric(18,2)
  from jsonb_array_elements(p_lines) x;
  return v_transaction_id;
end; $$;

create or replace view public.financial_account_balances with (security_invoker = true) as
select a.network_id, a.id as account_id, a.account_type, a.name, a.owner_user_id,
  coalesce(sum(case when a.account_type = 'income' then p.credit_amount - p.debit_amount
    else p.debit_amount - p.credit_amount end), 0)::numeric(18,2) as balance
from public.financial_accounts a
left join public.financial_postings p on p.account_id = a.id and p.network_id = a.network_id
group by a.network_id, a.id, a.account_type, a.name, a.owner_user_id;

alter table public.financial_transactions enable row level security;
alter table public.financial_postings enable row level security;
create policy financial_transactions_read_member on public.financial_transactions
  for select to authenticated using (public.live_net_can_access_operations(network_id));
create policy financial_postings_read_member on public.financial_postings
  for select to authenticated using (public.live_net_can_access_operations(network_id));

revoke all on function public.live_net_create_financial_account(uuid,text,text,uuid) from public, anon;
revoke all on function public.live_net_post_financial_transaction(uuid,text,text,text,jsonb,text,timestamptz) from public, anon;
grant execute on function public.live_net_create_financial_account(uuid,text,text,uuid) to authenticated;
grant execute on function public.live_net_post_financial_transaction(uuid,text,text,text,jsonb,text,timestamptz) to authenticated;
grant select on public.financial_transactions, public.financial_postings, public.financial_account_balances to authenticated;

commit;
