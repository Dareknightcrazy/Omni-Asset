-- Omni-Asset Universal Coin Wallet — Supabase/Postgres foundation
-- Apply only after creating a Supabase project and reviewing the deployment checklist.
-- All balances and mutations are server-side. Never trust client-supplied balances or prices.

create extension if not exists pgcrypto;

create table if not exists public.coin_wallets (
  user_id uuid primary key references auth.users(id) on delete cascade,
  available_coins bigint not null default 0 check (available_coins >= 0),
  reserved_coins bigint not null default 0 check (reserved_coins >= 0),
  purchased_coins bigint not null default 0 check (purchased_coins >= 0),
  promotional_coins bigint not null default 0 check (promotional_coins >= 0),
  updated_at timestamptz not null default now()
);

create table if not exists public.coin_ledger (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  event_key text not null,
  event_type text not null check (event_type in ('purchase_credit','daily_reward','streak_reward','reserve','spend','refund','admin_adjustment')),
  bucket text not null check (bucket in ('purchased','promotional','mixed')),
  amount bigint not null check (amount > 0),
  reference_id text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  unique(user_id, event_key)
);

create table if not exists public.coin_tool_catalog (
  tool_key text primary key,
  display_name text not null,
  coin_cost bigint not null check (coin_cost >= 0),
  enabled boolean not null default false,
  updated_at timestamptz not null default now()
);

create table if not exists public.coin_tool_usages (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  tool_key text not null references public.coin_tool_catalog(tool_key),
  coin_cost bigint not null check (coin_cost >= 0),
  status text not null default 'reserved' check (status in ('reserved','succeeded','refunded')),
  reserved_at timestamptz not null default now(),
  completed_at timestamptz,
  unique(user_id, request_id)
);

create table if not exists public.coin_reward_policy (
  id boolean primary key default true check (id),
  daily_login_coins bigint check (daily_login_coins is null or daily_login_coins >= 0),
  streak_bonus_coins bigint check (streak_bonus_coins is null or streak_bonus_coins >= 0),
  streak_days integer not null default 7 check (streak_days = 7),
  enabled boolean not null default false,
  updated_at timestamptz not null default now()
);
insert into public.coin_reward_policy(id) values (true) on conflict (id) do nothing;

create table if not exists public.coin_reward_claims (
  user_id uuid not null references auth.users(id) on delete cascade,
  reward_date date not null,
  daily_coins bigint not null check (daily_coins >= 0),
  streak_bonus bigint not null default 0 check (streak_bonus >= 0),
  streak_count integer not null check (streak_count between 1 and 7),
  created_at timestamptz not null default now(),
  primary key(user_id, reward_date)
);

alter table public.coin_wallets enable row level security;
alter table public.coin_ledger enable row level security;
alter table public.coin_tool_catalog enable row level security;
alter table public.coin_tool_usages enable row level security;
alter table public.coin_reward_policy enable row level security;
alter table public.coin_reward_claims enable row level security;

create policy "users read own wallet" on public.coin_wallets for select using (auth.uid() = user_id);
create policy "users read own ledger" on public.coin_ledger for select using (auth.uid() = user_id);
create policy "users read own usages" on public.coin_tool_usages for select using (auth.uid() = user_id);
create policy "users read own reward claims" on public.coin_reward_claims for select using (auth.uid() = user_id);
create policy "authenticated read enabled tool catalog" on public.coin_tool_catalog for select to authenticated using (enabled = true);
-- No client insert/update/delete policies: mutations must go through the RPCs below.

create or replace function public.coin_claim_daily_reward()
returns jsonb language plpgsql security definer set search_path = public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_today date := (now() at time zone 'utc')::date;
  v_yesterday date := (now() at time zone 'utc')::date - 1;
  v_daily bigint;
  v_bonus bigint;
  v_enabled boolean;
  v_streak integer := 1;
  v_last date;
  v_wallet public.coin_wallets%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select daily_login_coins, streak_bonus_coins, enabled
    into v_daily, v_bonus, v_enabled from public.coin_reward_policy where id = true;
  if not coalesce(v_enabled,false) or v_daily is null or v_bonus is null then
    raise exception 'Daily rewards are not configured yet';
  end if;
  insert into public.coin_wallets(user_id) values(v_user) on conflict do nothing;
  select * into v_wallet from public.coin_wallets where user_id=v_user for update;
  select max(reward_date) into v_last from public.coin_reward_claims where user_id=v_user;
  if exists(select 1 from public.coin_reward_claims where user_id=v_user and reward_date=v_today) then
    return jsonb_build_object('claimed',false,'reason','already_claimed_today','available_coins',v_wallet.available_coins);
  end if;
  if v_last = v_yesterday then
    select streak_count into v_streak from public.coin_reward_claims
      where user_id=v_user and reward_date=v_last;
    v_streak := least(coalesce(v_streak,0)+1,7);
  end if;
  insert into public.coin_reward_claims(user_id,reward_date,daily_coins,streak_bonus,streak_count)
    values(v_user,v_today,v_daily,case when v_streak=7 then v_bonus else 0 end,v_streak);
  update public.coin_wallets set
    available_coins=available_coins+v_daily+case when v_streak=7 then v_bonus else 0 end,
    promotional_coins=promotional_coins+v_daily+case when v_streak=7 then v_bonus else 0 end,
    updated_at=now()
    where user_id=v_user returning * into v_wallet;
  insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,metadata)
    values(v_user,'daily:'||v_today::text,'daily_reward','promotional',v_daily,
      jsonb_build_object('streak_count',v_streak));
  if v_streak=7 then
    insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,metadata)
      values(v_user,'streak:'||v_today::text,'streak_reward','promotional',v_bonus,
        jsonb_build_object('streak_days',7));
  end if;
  return jsonb_build_object('claimed',true,'daily_coins',v_daily,
    'streak_bonus',case when v_streak=7 then v_bonus else 0 end,
    'streak_count',v_streak,'available_coins',v_wallet.available_coins);
end; $$;

create or replace function public.coin_reserve_tool_usage(p_request_id uuid, p_tool_key text)
returns jsonb language plpgsql security definer set search_path = public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_cost bigint;
  v_enabled boolean;
  v_wallet public.coin_wallets%rowtype;
  v_usage public.coin_tool_usages%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_request_id is null or p_tool_key is null then raise exception 'Request ID and tool key are required'; end if;
  insert into public.coin_wallets(user_id) values(v_user) on conflict do nothing;
  select * into v_wallet from public.coin_wallets where user_id=v_user for update;
  select * into v_usage from public.coin_tool_usages where user_id=v_user and request_id=p_request_id;
  if found then
    return jsonb_build_object('request_id',v_usage.request_id,'status',v_usage.status,'coin_cost',v_usage.coin_cost,'idempotent_replay',true);
  end if;
  select coin_cost,enabled into v_cost,v_enabled from public.coin_tool_catalog where tool_key=p_tool_key;
  if not found or not v_enabled then raise exception 'Tool is unavailable'; end if;
  if v_wallet.available_coins < v_cost then raise exception 'Insufficient coins'; end if;
  update public.coin_wallets set available_coins=available_coins-v_cost,
    reserved_coins=reserved_coins+v_cost, updated_at=now() where user_id=v_user;
  insert into public.coin_tool_usages(user_id,request_id,tool_key,coin_cost)
    values(v_user,p_request_id,p_tool_key,v_cost);
  insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
    values(v_user,'reserve:'||p_request_id::text,'reserve','mixed',greatest(v_cost,1),p_tool_key);
  return jsonb_build_object('request_id',p_request_id,'status','reserved','coin_cost',v_cost);
end; $$;

create or replace function public.coin_complete_tool_usage(p_request_id uuid, p_success boolean)
returns jsonb language plpgsql security definer set search_path = public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_usage public.coin_tool_usages%rowtype;
  v_wallet public.coin_wallets%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select * into v_usage from public.coin_tool_usages
    where user_id=v_user and request_id=p_request_id for update;
  if not found then raise exception 'Usage request not found'; end if;
  if v_usage.status <> 'reserved' then
    return jsonb_build_object('request_id',p_request_id,'status',v_usage.status,'idempotent_replay',true);
  end if;
  select * into v_wallet from public.coin_wallets where user_id=v_user for update;
  if p_success then
    update public.coin_wallets set reserved_coins=reserved_coins-v_usage.coin_cost,
      updated_at=now() where user_id=v_user;
    update public.coin_tool_usages set status='succeeded',completed_at=now() where id=v_usage.id;
    if v_usage.coin_cost > 0 then
      insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
        values(v_user,'spend:'||p_request_id::text,'spend','mixed',v_usage.coin_cost,v_usage.tool_key);
    end if;
  else
    update public.coin_wallets set available_coins=available_coins+v_usage.coin_cost,
      reserved_coins=reserved_coins-v_usage.coin_cost, updated_at=now() where user_id=v_user;
    update public.coin_tool_usages set status='refunded',completed_at=now() where id=v_usage.id;
    if v_usage.coin_cost > 0 then
      insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
        values(v_user,'refund:'||p_request_id::text,'refund','mixed',v_usage.coin_cost,v_usage.tool_key);
    end if;
  end if;
  select * into v_wallet from public.coin_wallets where user_id=v_user;
  return jsonb_build_object('request_id',p_request_id,'status',case when p_success then 'succeeded' else 'refunded' end,
    'available_coins',v_wallet.available_coins,'reserved_coins',v_wallet.reserved_coins);
end; $$;

revoke all on function public.coin_claim_daily_reward() from public;
revoke all on function public.coin_reserve_tool_usage(uuid,text) from public;
revoke all on function public.coin_complete_tool_usage(uuid,boolean) from public;
grant execute on function public.coin_claim_daily_reward() to authenticated;
grant execute on function public.coin_reserve_tool_usage(uuid,text) to authenticated;
grant execute on function public.coin_complete_tool_usage(uuid,boolean) to authenticated;
