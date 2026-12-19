-- Omni-Asset one-time Welcome Spin Wheel.
-- Prize selection is server-side, cryptographically random, and one claim per account.
-- Apply after 202612190001_universal_coin_wallet.sql.

alter table public.coin_ledger
  drop constraint if exists coin_ledger_event_type_check;
alter table public.coin_ledger
  add constraint coin_ledger_event_type_check
  check (event_type in (
    'purchase_credit','daily_reward','streak_reward','welcome_spin',
    'reserve','spend','refund','admin_adjustment'
  ));

create table if not exists public.coin_welcome_spin_claims (
  user_id uuid primary key references auth.users(id) on delete cascade,
  reward_coins bigint not null check (reward_coins between 0 and 100),
  roll_value integer not null check (roll_value between 0 and 9999),
  created_at timestamptz not null default now()
);

alter table public.coin_welcome_spin_claims enable row level security;
create policy "users read own welcome spin" on public.coin_welcome_spin_claims
  for select using (auth.uid() = user_id);

create or replace function public.coin_claim_welcome_spin()
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_wallet public.coin_wallets%rowtype;
  v_existing public.coin_welcome_spin_claims%rowtype;
  v_bytes bytea;
  v_roll integer;
  v_prize bigint;
begin
  if v_user is null then raise exception 'Authentication required'; end if;

  insert into public.coin_wallets(user_id) values(v_user) on conflict do nothing;
  select * into v_wallet from public.coin_wallets where user_id = v_user for update;

  select * into v_existing from public.coin_welcome_spin_claims where user_id = v_user;
  if found then
    return jsonb_build_object(
      'claimed', false,
      'reason', 'already_claimed',
      'reward_coins', v_existing.reward_coins,
      'created_at', v_existing.created_at
    );
  end if;

  -- Uniform roll from 0..9999 using PostgreSQL's cryptographic random bytes.
  v_bytes := gen_random_bytes(4);
  v_roll := (
    get_byte(v_bytes, 0)::bigint * 16777216 +
    get_byte(v_bytes, 1)::bigint * 65536 +
    get_byte(v_bytes, 2)::bigint * 256 +
    get_byte(v_bytes, 3)::bigint
  ) % 10000;

  -- Weighted prizes (basis points): 0:100, 5:2000, 10:2500,
  -- 15:1800, 20:1400, 30:1000, 50:700, 75:400, 100:100.
  v_prize := case
    when v_roll < 100 then 0
    when v_roll < 2100 then 5
    when v_roll < 4600 then 10
    when v_roll < 6400 then 15
    when v_roll < 7800 then 20
    when v_roll < 8800 then 30
    when v_roll < 9500 then 50
    when v_roll < 9900 then 75
    else 100
  end;

  insert into public.coin_welcome_spin_claims(user_id, reward_coins, roll_value)
    values(v_user, v_prize, v_roll);

  if v_prize > 0 then
    update public.coin_wallets
      set available_coins = available_coins + v_prize,
          promotional_coins = promotional_coins + v_prize,
          updated_at = now()
      where user_id = v_user;

    insert into public.coin_ledger(user_id, event_key, event_type, bucket, amount, metadata)
      values(
        v_user,
        'welcome-spin:' || v_user::text,
        'welcome_spin',
        'promotional',
        v_prize,
        jsonb_build_object('roll_value', v_roll, 'one_time', true)
      );
  end if;

  return jsonb_build_object(
    'claimed', true,
    'reward_coins', v_prize,
    'available_coins', (select available_coins from public.coin_wallets where user_id = v_user)
  );
end;
$$;

revoke all on function public.coin_claim_welcome_spin() from public;
grant execute on function public.coin_claim_welcome_spin() to authenticated;
