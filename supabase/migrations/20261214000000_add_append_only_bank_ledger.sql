-- Codlont Bank: append-only ledger foundation.
-- This migration is additive. It does not change customer balances or existing
-- transaction flows. Those will be moved to an atomic posting function only
-- after the current account/transaction schema and RLS policies are verified.

create table if not exists public.bank_ledger_entries (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.bank_accounts(id) on delete restrict,
  transaction_reference text not null,
  entry_side text not null check (entry_side in ('debit', 'credit')),
  amount numeric(20, 2) not null check (amount > 0),
  currency_code text not null check (char_length(currency_code) = 3),
  description text not null default '',
  created_at timestamptz not null default now(),
  metadata jsonb not null default '{}'::jsonb
);

create index if not exists bank_ledger_entries_account_created_idx
  on public.bank_ledger_entries (account_id, created_at desc);

create index if not exists bank_ledger_entries_reference_idx
  on public.bank_ledger_entries (transaction_reference);

-- A transaction may have only one debit or credit line for a given account.
create unique index if not exists bank_ledger_entries_transaction_account_side_uidx
  on public.bank_ledger_entries (transaction_reference, account_id, entry_side);

-- Ledger history is append-only: corrections must be made with compensating
-- entries, never by rewriting or deleting the original financial record.
create or replace function public.prevent_bank_ledger_entry_mutation()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $$
begin
  raise exception 'Ledger entries are immutable; post a correcting entry instead.';
end;
$$;

drop trigger if exists bank_ledger_entries_immutable
  on public.bank_ledger_entries;

create trigger bank_ledger_entries_immutable
before update or delete on public.bank_ledger_entries
for each row execute function public.prevent_bank_ledger_entry_mutation();

alter table public.bank_ledger_entries enable row level security;

-- No browser role receives direct access. Future ledger posting and authorized
-- reporting must be exposed through audited server-side functions.
revoke all on public.bank_ledger_entries from anon, authenticated;
grant all on public.bank_ledger_entries to service_role;

comment on table public.bank_ledger_entries is
  'Append-only double-entry ledger lines. Debit and credit amounts are positive; balance changes are not applied by this table alone.';
comment on column public.bank_ledger_entries.transaction_reference is
  'Stable reference shared by all ledger lines belonging to one posted transaction.';
