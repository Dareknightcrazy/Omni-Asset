-- Safety gate: P2P cannot be enabled until historical and ongoing bucket accounting is reconciled.
-- This is intentionally fail-closed. Do not set ready=true until audited reconciliation and tests pass.

create table if not exists public.coin_wallet_safety_state (
  id boolean primary key default true check (id),
  bucket_accounting_ready boolean not null default false,
  reviewed_at timestamptz,
  review_reference text,
  updated_at timestamptz not null default now(),
  check (not bucket_accounting_ready or (reviewed_at is not null and review_reference is not null))
);
insert into public.coin_wallet_safety_state(id, bucket_accounting_ready)
values (true, false) on conflict (id) do nothing;
alter table public.coin_wallet_safety_state enable row level security;
-- No client policies. Only trusted database administration may update this state.

create or replace function public.coin_guard_p2p_enablement()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ready boolean := false;
  v_unreconciled_wallets boolean := false;
begin
  if new.enabled then
    select bucket_accounting_ready into v_ready
      from public.coin_wallet_safety_state where id = true;
    select exists(select 1 from public.coin_wallets where not bucket_accounting_ready)
      into v_unreconciled_wallets;
    if not coalesce(v_ready, false) or v_unreconciled_wallets then
      raise exception 'P2P cannot be enabled: wallet bucket accounting has not been reconciled and approved for every existing wallet';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists coin_p2p_requires_reconciled_wallet on public.coin_p2p_policy;
create trigger coin_p2p_requires_reconciled_wallet
  before insert or update on public.coin_p2p_policy
  for each row execute function public.coin_guard_p2p_enablement();

revoke all on public.coin_wallet_safety_state from anon, authenticated;
revoke all on function public.coin_guard_p2p_enablement() from public, anon, authenticated;
