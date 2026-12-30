-- LIVE NET fresh database: ledger integrity and append-only protection
-- Depends on 001_core_foundation.sql, 002_inventory_ledger.sql, 003_financial_ledger.sql, 004_cards_and_sales.sql, 005_device_sync.sql, 006_maintenance_allocation.sql.
begin;

alter table public.financial_accounts add constraint financial_accounts_id_network_uq unique (id, network_id);
alter table public.financial_postings add constraint financial_postings_account_network_fk
  foreign key (account_id, network_id) references public.financial_accounts(id, network_id);
alter table public.payment_receipts add constraint payment_receipts_account_network_fk
  foreign key (account_id, network_id) references public.financial_accounts(id, network_id);
alter table public.maintenance_allocations add constraint maintenance_allocations_id_network_uq unique (id, network_id);
alter table public.maintenance_allocations add constraint maintenance_allocations_source_network_fk
  foreign key (source_account_id, network_id) references public.financial_accounts(id, network_id);
alter table public.maintenance_allocations add constraint maintenance_allocations_target_network_fk
  foreign key (maintenance_account_id, network_id) references public.financial_accounts(id, network_id);
alter table public.maintenance_allocations add constraint maintenance_allocations_transaction_network_fk
  foreign key (financial_transaction_id, network_id) references public.financial_transactions(id, network_id);

create or replace function public.live_net_reject_ledger_mutation()
returns trigger language plpgsql set search_path = '' as $$
begin
  raise exception 'Ledger records are append-only; post a correcting or reversal transaction instead';
end; $$;

drop trigger if exists financial_transactions_append_only on public.financial_transactions;
create trigger financial_transactions_append_only before update or delete on public.financial_transactions
for each row execute function public.live_net_reject_ledger_mutation();
drop trigger if exists financial_postings_append_only on public.financial_postings;
create trigger financial_postings_append_only before update or delete on public.financial_postings
for each row execute function public.live_net_reject_ledger_mutation();
drop trigger if exists stock_movements_append_only on public.stock_movements;
create trigger stock_movements_append_only before update or delete on public.stock_movements
for each row execute function public.live_net_reject_ledger_mutation();
drop trigger if exists card_inventory_movements_append_only on public.card_inventory_movements;
create trigger card_inventory_movements_append_only before update or delete on public.card_inventory_movements
for each row execute function public.live_net_reject_ledger_mutation();
drop trigger if exists sync_events_append_only on public.sync_events;
create trigger sync_events_append_only before update or delete on public.sync_events
for each row execute function public.live_net_reject_ledger_mutation();
drop trigger if exists audit_events_append_only on public.audit_events;
create trigger audit_events_append_only before update or delete on public.audit_events
for each row execute function public.live_net_reject_ledger_mutation();

revoke all on function public.live_net_reject_ledger_mutation() from public, anon, authenticated;

commit;
