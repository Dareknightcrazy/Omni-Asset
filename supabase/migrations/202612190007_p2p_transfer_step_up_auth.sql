-- Transfer step-up authorization: passkey primary, OTP fallback.
-- The browser NEVER writes grants or marks an OTP/passkey as verified.
-- A trusted Supabase Edge Function must validate the factor and mint a one-time grant.

create extension if not exists pgcrypto;

create table if not exists public.coin_transfer_passkey_credentials (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  credential_id text not null unique,
  public_key bytea not null,
  sign_count bigint not null default 0 check (sign_count >= 0),
  transports text[] not null default '{}',
  created_at timestamptz not null default now(),
  last_used_at timestamptz
);
create index if not exists coin_transfer_passkey_user_idx
  on public.coin_transfer_passkey_credentials(user_id);

create table if not exists public.coin_transfer_auth_challenges (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  challenge_hash bytea not null unique,
  purpose text not null check (purpose in ('passkey_register','passkey_authenticate','otp_fallback')),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists coin_transfer_auth_challenges_user_idx
  on public.coin_transfer_auth_challenges(user_id, created_at desc);

create table if not exists public.coin_transfer_security_grants (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  token_hash bytea not null unique,
  verified_method text not null check (verified_method in ('passkey','otp_fallback')),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  created_at timestamptz not null default now(),
  check (expires_at > created_at)
);
create index if not exists coin_transfer_security_grants_user_idx
  on public.coin_transfer_security_grants(user_id, expires_at desc);

alter table public.coin_transfer_passkey_credentials enable row level security;
alter table public.coin_transfer_auth_challenges enable row level security;
alter table public.coin_transfer_security_grants enable row level security;
-- No client policies. Only trusted server-side functions/service role can access these tables.

-- Only the trusted authorization Edge Function (service_role) may mint a short-lived grant
-- after validating a WebAuthn assertion OR a verified OTP fallback.
create or replace function public.coin_mint_transfer_security_grant(
  p_user_id uuid,
  p_token_hash bytea,
  p_verified_method text
)
returns timestamptz
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_expires timestamptz := now() + interval '2 minutes';
begin
  if p_user_id is null or p_token_hash is null or octet_length(p_token_hash) <> 32 then
    raise exception 'Invalid authorization grant parameters';
  end if;
  if p_verified_method not in ('passkey','otp_fallback') then
    raise exception 'Unsupported verification method';
  end if;
  insert into public.coin_transfer_security_grants(
    user_id, token_hash, verified_method, expires_at
  ) values (p_user_id, p_token_hash, p_verified_method, v_expires);
  return v_expires;
end;
$$;

-- Drop the old callable RPC so clients cannot bypass step-up verification.
drop function if exists public.coin_transfer_to_user(text,bigint,uuid);

create or replace function public.coin_transfer_to_user(
  p_recipient_public_id text,
  p_amount_coins bigint,
  p_idempotency_key uuid,
  p_authorization_token text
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
  v_prior public.coin_p2p_transfers%rowtype;
  v_purchased_debit bigint;
  v_received_debit bigint;
  v_sent_today bigint;
  v_transfer_id uuid;
  v_bucket text;
  v_grant_id uuid;
  v_verified_method text;
begin
  if v_sender is null then raise exception 'Authentication required'; end if;
  if p_idempotency_key is null then raise exception 'Idempotency key is required'; end if;
  if p_amount_coins is null then raise exception 'Transfer amount is required'; end if;
  if p_authorization_token is null or length(p_authorization_token) < 32 then
    raise exception 'Fresh passkey or OTP verification is required';
  end if;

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

  -- Fast path for completed idempotent retries.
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

  -- Lock BOTH wallets in stable UUID order before locking either individually.
  -- This prevents opposite-direction transfers from acquiring locks in reverse order.
  perform user_id from public.coin_wallets
    where user_id in (v_sender, v_recipient)
    order by user_id
    for update;

  -- Re-check after the locks so concurrent duplicate requests cannot debit twice.
  select * into v_prior from public.coin_p2p_transfers
    where sender_id = v_sender and idempotency_key = p_idempotency_key;
  if found then
    return jsonb_build_object(
      'success', true, 'transfer_id', v_prior.id,
      'amount_coins', v_prior.amount_coins, 'idempotent_replay', true
    );
  end if;

  -- Consume a single-use, two-minute grant minted only by trusted server verification.
  update public.coin_transfer_security_grants
    set consumed_at = now()
    where user_id = v_sender
      and token_hash = digest(p_authorization_token, 'sha256')
      and consumed_at is null
      and expires_at > now()
    returning id, verified_method into v_grant_id, v_verified_method;
  if v_grant_id is null then
    raise exception 'Transfer authorization is invalid, expired, or already used';
  end if;

  select * into v_sender_wallet from public.coin_wallets where user_id = v_sender;
  if v_sender_wallet.available_coins < p_amount_coins then
    raise exception 'Insufficient available coins';
  end if;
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
    v_purchased_debit, v_received_debit, 0, p_idempotency_key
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
      jsonb_build_object(
        'recipient_public_id', upper(trim(p_recipient_public_id)),
        'purchased_debited', v_purchased_debit,
        'received_debited', v_received_debit,
        'verified_method', v_verified_method
      )
    );
  insert into public.coin_ledger(user_id, event_key, event_type, bucket, amount, reference_id, metadata)
    values (
      v_recipient, 'p2p-received:' || v_transfer_id::text, 'p2p_received', 'received',
      p_amount_coins, v_transfer_id::text,
      jsonb_build_object(
        'sender_public_id', (select public_id from public.omni_user_profiles where user_id = v_sender)
      )
    );

  return jsonb_build_object(
    'success', true, 'transfer_id', v_transfer_id,
    'amount_coins', p_amount_coins, 'fee_coins', 0,
    'recipient_public_id', upper(trim(p_recipient_public_id)),
    'verified_method', v_verified_method
  );
end;
$$;

revoke all on function public.coin_mint_transfer_security_grant(uuid,bytea,text) from public, anon, authenticated;
grant execute on function public.coin_mint_transfer_security_grant(uuid,bytea,text) to service_role;

revoke all on function public.coin_transfer_to_user(text,bigint,uuid,text) from public;
grant execute on function public.coin_transfer_to_user(text,bigint,uuid,text) to authenticated;
