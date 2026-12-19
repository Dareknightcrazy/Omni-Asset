-- Omni-Asset public account IDs and peer-to-peer coin transfer foundation.
-- Apply after migrations 001..005. P2P is intentionally DISABLED by default.
-- Do not enable until all fixed-price and metered-session spending paths debit exact wallet buckets.

create extension if not exists pgcrypto;

alter table public.coin_wallets
  add column if not exists received_coins bigint not null default 0 check (received_coins >= 0);

create table if not exists public.omni_user_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  public_id text not null unique
    default ('OMNI-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))),
  created_at timestamptz not null default now(),
  constraint omni_user_profiles_public_id_format
    check (public_id ~ '^OMNI-[A-F0-9]{12}$')
);

alter table public.omni_user_profiles enable row level security;
create policy "users read own Omni ID" on public.omni_user_profiles
  for select using (auth.uid() = user_id);
-- No client writes. IDs are generated and managed by trusted database code.

create or replace function public.omni_create_user_profile()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  insert into public.omni_user_profiles(user_id)
  values (new.id)
  on conflict (user_id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_omni_profile on auth.users;
create trigger on_auth_user_created_omni_profile
  after insert on auth.users
  for each row execute procedure public.omni_create_user_profile();

insert into public.omni_user_profiles(user_id)
select id from auth.users
on conflict (user_id) do nothing;

create table if not exists public.coin_p2p_policy (
  id boolean primary key default true check (id),
  enabled boolean not null default false,
  min_transfer_coins bigint not null default 5 check (min_transfer_coins >= 5),
  max_transfer_coins bigint not null default 5000 check (max_transfer_coins >= min_transfer_coins),
  daily_send_limit_coins bigint not null default 10000 check (daily_send_limit_coins >= max_transfer_coins),
  transfer_fee_coins bigint not null default 0 check (transfer_fee_coins >= 0),
  updated_at timestamptz not null default now()
);
insert into public.coin_p2p_policy(id, enabled) values (true, false)
on conflict (id) do nothing;
alter table public.coin_p2p_policy enable row level security;
-- Policy is not directly readable or writable by clients.

create table if not exists public.coin_p2p_transfers (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references auth.users(id) on delete restrict,
  recipient_id uuid not null references auth.users(id) on delete restrict,
  amount_coins bigint not null check (amount_coins >= 5),
  purchased_coins_debited bigint not null default 0 check (purchased_coins_debited >= 0),
  received_coins_debited bigint not null default 0 check (received_coins_debited >= 0),
  fee_coins bigint not null default 0 check (fee_coins >= 0),
  idempotency_key uuid not null,
  created_at timestamptz not null default now(),
  constraint coin_p2p_no_self_transfer check (sender_id <> recipient_id),
  constraint coin_p2p_bucket_sum check (
    purchased_coins_debited + received_coins_debited = amount_coins
  ),
  unique(sender_id, idempotency_key)
);
create index if not exists coin_p2p_transfers_sender_date_idx
  on public.coin_p2p_transfers(sender_id, created_at desc);
create index if not exists coin_p2p_transfers_recipient_date_idx
  on public.coin_p2p_transfers(recipient_id, created_at desc);

alter table public.coin_p2p_transfers enable row level security;
create policy "users read own sent or received transfers"
  on public.coin_p2p_transfers for select
  using (auth.uid() = sender_id or auth.uid() = recipient_id);

-- Extend the existing ledger vocabulary for incoming/outgoing transfers and received coins.
alter table public.coin_ledger drop constraint if exists coin_ledger_event_type_check;
alter table public.coin_ledger add constraint coin_ledger_event_type_check
  check (event_type in (
    'purchase_credit','daily_reward','streak_reward','welcome_spin',
    'reserve','spend','refund','admin_adjustment','p2p_sent','p2p_received'
  ));
alter table public.coin_ledger drop constraint if exists coin_ledger_bucket_check;
alter table public.coin_ledger add constraint coin_ledger_bucket_check
  check (bucket in ('purchased','promotional','received','mixed'));

-- Resolve an ID without exposing auth.users or wallet information.
create or replace function public.omni_lookup_user_id(p_public_id text)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_public_id text := upper(trim(coalesce(p_public_id, '')));
  v_match text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if v_public_id !~ '^OMNI-[A-F0-9]{12}$' then
    return jsonb_build_object('found', false);
  end if;
  select p.public_id into v_match
    from public.omni_user_profiles p
    where p.public_id = v_public_id;
  if v_match is null then
    return jsonb_build_object('found', false);
  end if;
  return jsonb_build_object('found', true, 'public_id', v_match);
end;
$$;

-- Atomic, authenticated transfer. Promotional rewards and top-up bonus coins
-- are deliberately non-transferable. Incoming coins enter a separate received bucket.
create or replace function public.coin_transfer_to_user(
  p_recipient_public_id text,
  p_amount_coins bigint,
  p_idempotency_key uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_sender uuid := auth.uid();
  v_recipient uuid;
  v_policy public.coin_p2p_policy%rowtype;
  v_sender_wallet public.coin_wallets%rowtype;
  v_recipient_wallet public.coin_wallets%rowtype;
  v_prior public.coin_p2p_transfers%rowtype;
  v_purchased_debit bigint;
  v_received_debit bigint;
  v_sent_today bigint;
  v_transfer_id uuid;
  v_bucket text;
begin
  if v_sender is null then raise exception 'Authentication required'; end if;
  if p_idempotency_key is null then raise exception 'Idempotency key is required'; end if;
  if p_amount_coins is null then raise exception 'Transfer amount is required'; end if;

  select * into v_policy from public.coin_p2p_policy where id = true;
  if not coalesce(v_policy.enabled, false) then
    raise exception 'Peer-to-peer transfers are not enabled yet';
  end if;
  if v_policy.transfer_fee_coins <> 0 then
    raise exception 'Non-zero transfer fees are not supported in this release';
  end if;
  if p_amount_coins < v_policy.min_transfer_coins
     or p_amount_coins > v_policy.max_transfer_coins then
    raise exception 'Transfer amount is outside the allowed range';
  end if;

  select * into v_prior from public.coin_p2p_transfers
    where sender_id = v_sender and idempotency_key = p_idempotency_key;
  if found then
    return jsonb_build_object(
      'success', true, 'transfer_id', v_prior.id,
      'amount_coins', v_prior.amount_coins, 'idempotent_replay', true
    );
  end if;

  select user_id into v_recipient
    from public.omni_user_profiles
    where public_id = upper(trim(p_recipient_public_id));
  if v_recipient is null then raise exception 'Recipient Omni ID not found'; end if;
  if v_recipient = v_sender then raise exception 'Self-transfer is not allowed'; end if;

  insert into public.coin_wallets(user_id) values (v_sender) on conflict do nothing;
  insert into public.coin_wallets(user_id) values (v_recipient) on conflict do nothing;

  -- Lock both wallets in stable UUID order to reduce deadlock risk for opposite-direction transfers.
  perform user_id from public.coin_wallets
    where user_id in (v_sender, v_recipient)
    order by user_id
    for update;

  -- Re-check idempotency after taking the sender wallet lock.
  select * into v_prior from public.coin_p2p_transfers
    where sender_id = v_sender and idempotency_key = p_idempotency_key;
  if found then
    return jsonb_build_object(
      'success', true, 'transfer_id', v_prior.id,
      'amount_coins', v_prior.amount_coins, 'idempotent_replay', true
    );
  end if;

  select * into v_sender_wallet from public.coin_wallets where user_id = v_sender;
  select * into v_recipient_wallet from public.coin_wallets where user_id = v_recipient;

  if v_sender_wallet.available_coins < p_amount_coins then
    raise exception 'Insufficient available coins';
  end if;

  -- This migration only transfers purchased and previously received buckets.
  -- Promotional rewards are excluded. Exact bucket accounting must be live before enabling.
  if v_sender_wallet.purchased_coins + coalesce(v_sender_wallet.received_coins, 0) < p_amount_coins then
    raise exception 'Insufficient transferable coins';
  end if;

  select coalesce(sum(amount_coins), 0) into v_sent_today
    from public.coin_p2p_transfers
    where sender_id = v_sender
      and created_at >= ((now() at time zone 'utc')::date::timestamp at time zone 'utc');
  if v_sent_today + p_amount_coins > v_policy.daily_send_limit_coins then
    raise exception 'Daily transfer limit exceeded';
  end if;

  v_purchased_debit := least(v_sender_wallet.purchased_coins, p_amount_coins);
  v_received_debit := p_amount_coins - v_purchased_debit;
  v_bucket := case
    when v_purchased_debit > 0 and v_received_debit > 0 then 'mixed'
    when v_purchased_debit > 0 then 'purchased'
    else 'received'
  end;

  insert into public.coin_p2p_transfers(
    sender_id, recipient_id, amount_coins,
    purchased_coins_debited, received_coins_debited, fee_coins, idempotency_key
  ) values (
    v_sender, v_recipient, p_amount_coins,
    v_purchased_debit, v_received_debit, v_policy.transfer_fee_coins, p_idempotency_key
  ) returning id into v_transfer_id;

  update public.coin_wallets
    set available_coins = available_coins - p_amount_coins,
        purchased_coins = purchased_coins - v_purchased_debit,
        received_coins = coalesce(received_coins, 0) - v_received_debit,
        updated_at = now()
    where user_id = v_sender;

  update public.coin_wallets
    set available_coins = available_coins + p_amount_coins,
        received_coins = coalesce(received_coins, 0) + p_amount_coins,
        updated_at = now()
    where user_id = v_recipient;

  insert into public.coin_ledger(user_id, event_key, event_type, bucket, amount, reference_id, metadata)
    values (
      v_sender, 'p2p-sent:' || v_transfer_id::text, 'p2p_sent', v_bucket,
      p_amount_coins, v_transfer_id::text,
      jsonb_build_object('recipient_public_id', upper(trim(p_recipient_public_id)),
        'purchased_debited', v_purchased_debit, 'received_debited', v_received_debit)
    );
  insert into public.coin_ledger(user_id, event_key, event_type, bucket, amount, reference_id, metadata)
    values (
      v_recipient, 'p2p-received:' || v_transfer_id::text, 'p2p_received', 'received',
      p_amount_coins, v_transfer_id::text,
      jsonb_build_object('sender_public_id',
        (select public_id from public.omni_user_profiles where user_id = v_sender))
    );

  return jsonb_build_object(
    'success', true, 'transfer_id', v_transfer_id,
    'amount_coins', p_amount_coins, 'fee_coins', v_policy.transfer_fee_coins,
    'recipient_public_id', upper(trim(p_recipient_public_id))
  );
end;
$$;

revoke all on function public.omni_create_user_profile() from public;
revoke all on function public.omni_lookup_user_id(text) from public;
revoke all on function public.coin_transfer_to_user(text,bigint,uuid) from public;
grant execute on function public.omni_lookup_user_id(text) to authenticated;
grant execute on function public.coin_transfer_to_user(text,bigint,uuid) to authenticated;
