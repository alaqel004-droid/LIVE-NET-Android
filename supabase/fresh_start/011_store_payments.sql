-- LIVE NET fresh schema: store payment receipt submission and administrator review.
-- Depends on 001 through 010.
begin;

create table if not exists public.store_payment_submissions (
  id uuid primary key default gen_random_uuid(),
  network_id uuid not null references public.networks(id) on delete cascade,
  store_id uuid not null,
  receipt_number text not null check(length(trim(receipt_number)) between 2 and 120),
  amount numeric(18,2) not null check(amount>0),
  payment_method text not null check(payment_method in ('CASH','BANK_TRANSFER')),
  status text not null default 'pending' check(status in ('pending','confirmed','rejected')),
  note text, transfer_reference text,
  idempotency_key text not null,
  created_by uuid not null references public.profiles(id),
  reviewed_by uuid references public.profiles(id), reviewed_at timestamptz, review_note text,
  financial_account_id uuid,
  financial_transaction_id uuid,
  created_at timestamptz not null default now(),
  foreign key(store_id,network_id) references public.stores(id,network_id),
  foreign key(financial_account_id,network_id) references public.financial_accounts(id,network_id),
  foreign key(financial_transaction_id,network_id) references public.financial_transactions(id,network_id),
  unique(network_id,idempotency_key)
);
create index if not exists store_payment_submissions_network_idx on public.store_payment_submissions(network_id,status,created_at desc);
create index if not exists store_payment_submissions_store_idx on public.store_payment_submissions(store_id,created_at desc);
alter table public.store_payment_submissions enable row level security;
create policy store_payment_submissions_read_member on public.store_payment_submissions for select to authenticated using(public.live_net_can_access_operations(network_id));
grant select on public.store_payment_submissions to authenticated;

create or replace function public.live_net_submit_store_payment(
  p_store_id uuid,p_receipt_number text,p_amount numeric,p_payment_method text,
  p_transfer_reference text,p_note text,p_idempotency_key text
) returns uuid language plpgsql security definer set search_path = '' as $ln_submit_store_payment$
declare v_network_id uuid;v_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select network_id into v_network_id from public.stores where id=p_store_id and status='active';
  if v_network_id is null then raise exception 'Active store not found'; end if;
  if not public.live_net_is_member(v_network_id) then raise exception 'Active network membership required'; end if;
  if not exists(select 1 from public.store_memberships where store_id=p_store_id and user_id=auth.uid() and status='active' and role in ('manager','operator')) then raise exception 'Store membership required'; end if;
  if p_receipt_number is null or length(trim(p_receipt_number))<2 or p_amount is null or p_amount<=0 then raise exception 'Invalid receipt details'; end if;
  if p_payment_method not in ('CASH','BANK_TRANSFER') then raise exception 'Unsupported payment method'; end if;
  if p_payment_method='BANK_TRANSFER' and nullif(trim(p_transfer_reference),'') is null then raise exception 'Bank transfer reference is required'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) not between 8 and 160 then raise exception 'Invalid idempotency key'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_network_id::text||':'||p_idempotency_key,0));
  select id into v_id from public.store_payment_submissions where network_id=v_network_id and idempotency_key=p_idempotency_key;
  if v_id is not null then
    if not exists(select 1 from public.store_payment_submissions where id=v_id and store_id=p_store_id and receipt_number=trim(p_receipt_number) and amount=p_amount and payment_method=p_payment_method and transfer_reference is not distinct from nullif(trim(p_transfer_reference),'')) then raise exception 'Payment request key reused with different details'; end if;
    return v_id;
  end if;
  insert into public.store_payment_submissions(network_id,store_id,receipt_number,amount,payment_method,transfer_reference,note,idempotency_key,created_by)
    values(v_network_id,p_store_id,trim(p_receipt_number),p_amount,p_payment_method,nullif(trim(p_transfer_reference),''),nullif(trim(p_note),''),p_idempotency_key,auth.uid()) returning id into v_id;
  return v_id;
end; $ln_submit_store_payment$;

create or replace function public.live_net_review_store_payment(
  p_receipt_id uuid,p_confirm boolean,p_financial_account_id uuid default null,p_review_note text default null
) returns uuid language plpgsql security definer set search_path = '' as $ln_review_store_payment$
declare v_row public.store_payment_submissions%rowtype;v_income_id uuid;v_tx_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select * into v_row from public.store_payment_submissions where id=p_receipt_id for update;
  if not found then raise exception 'Payment receipt not found'; end if;
  if not public.live_net_is_admin(v_row.network_id) then raise exception 'Network administrator permission required'; end if;
  if v_row.status<>'pending' then raise exception 'Only pending receipts can be reviewed'; end if;
  if p_confirm then
    if p_financial_account_id is null or not exists(select 1 from public.financial_accounts where id=p_financial_account_id and network_id=v_row.network_id and is_active and account_type in ('network','operational')) then raise exception 'Select a valid receiving financial account'; end if;
    select id into v_income_id from public.financial_accounts where network_id=v_row.network_id and account_type='income' and is_active order by created_at limit 1;
    if v_income_id is null then raise exception 'Income account is missing'; end if;
    v_tx_id:=public.live_net_post_financial_transaction(v_row.network_id,'income','Store payment receipt '||v_row.receipt_number,
      'store-payment:'||md5(v_row.id::text),jsonb_build_array(jsonb_build_object('account_id',p_financial_account_id,'debit',v_row.amount,'credit',0),jsonb_build_object('account_id',v_income_id,'debit',0,'credit',v_row.amount)),v_row.receipt_number,now());
  end if;
  update public.store_payment_submissions set status=case when p_confirm then 'confirmed' else 'rejected' end,
    financial_account_id=case when p_confirm then p_financial_account_id else null end,financial_transaction_id=v_tx_id,
    reviewed_by=auth.uid(),reviewed_at=now(),review_note=nullif(trim(p_review_note),'') where id=p_receipt_id;
  return p_receipt_id;
end; $ln_review_store_payment$;

revoke all on function public.live_net_submit_store_payment(uuid,text,numeric,text,text,text,text) from public,anon;
revoke all on function public.live_net_review_store_payment(uuid,boolean,uuid,text) from public,anon;
grant execute on function public.live_net_submit_store_payment(uuid,text,numeric,text,text,text,text) to authenticated;
grant execute on function public.live_net_review_store_payment(uuid,boolean,uuid,text) to authenticated;

commit;