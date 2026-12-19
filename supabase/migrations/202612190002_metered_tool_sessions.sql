-- Metered tool sessions: reserve a user-approved time budget, bill completed minutes
-- using database time, and release unused coins when the session ends.
-- Apply after 202612190001_universal_coin_wallet.sql.

alter table public.coin_tool_catalog
  add column if not exists session_rate_coins_per_minute bigint
  check (session_rate_coins_per_minute is null or session_rate_coins_per_minute > 0);

alter table public.coin_ledger drop constraint if exists coin_ledger_event_type_check;
alter table public.coin_ledger add constraint coin_ledger_event_type_check
  check (event_type in ('purchase_credit','daily_reward','streak_reward','reserve','spend','refund','admin_adjustment','session_reserve','session_charge','session_release'));

create table if not exists public.coin_tool_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  tool_key text not null references public.coin_tool_catalog(tool_key),
  rate_coins_per_minute bigint not null check (rate_coins_per_minute > 0),
  reserved_budget_coins bigint not null check (reserved_budget_coins > 0),
  charged_coins bigint not null default 0 check (charged_coins >= 0),
  billed_minutes integer not null default 0 check (billed_minutes >= 0),
  started_at timestamptz not null default now(),
  last_tick_at timestamptz not null default now(),
  ends_at timestamptz not null,
  ended_at timestamptz,
  status text not null default 'active' check (status in ('active','ended','expired','insufficient_funds')),
  idempotency_key uuid not null,
  unique(user_id, idempotency_key),
  check (charged_coins <= reserved_budget_coins),
  check (ends_at > started_at)
);

alter table public.coin_tool_sessions enable row level security;
create policy "users read own tool sessions" on public.coin_tool_sessions
  for select using (auth.uid() = user_id);

-- Start: user selects a maximum session duration; all coins for that budget are locked.
create or replace function public.coin_start_tool_session(
  p_idempotency_key uuid, p_tool_key text, p_max_minutes integer
) returns jsonb
language plpgsql security definer set search_path = public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_rate bigint;
  v_enabled boolean;
  v_budget bigint;
  v_wallet public.coin_wallets%rowtype;
  v_session public.coin_tool_sessions%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_idempotency_key is null or p_tool_key is null then raise exception 'Session key and tool key are required'; end if;
  if p_max_minutes is null or p_max_minutes < 1 or p_max_minutes > 240 then
    raise exception 'Session duration must be between 1 and 240 minutes';
  end if;
  select * into v_session from public.coin_tool_sessions
    where user_id=v_user and idempotency_key=p_idempotency_key;
  if found then
    return jsonb_build_object('session_id',v_session.id,'status',v_session.status,
      'reserved_budget_coins',v_session.reserved_budget_coins,'idempotent_replay',true);
  end if;
  select session_rate_coins_per_minute,enabled into v_rate,v_enabled
    from public.coin_tool_catalog where tool_key=p_tool_key;
  if not found or not v_enabled or v_rate is null then raise exception 'Metered session is unavailable'; end if;
  v_budget := v_rate * p_max_minutes;
  insert into public.coin_wallets(user_id) values(v_user) on conflict do nothing;
  select * into v_wallet from public.coin_wallets where user_id=v_user for update;
  if v_wallet.available_coins < v_budget then raise exception 'Insufficient coins for selected session budget'; end if;
  update public.coin_wallets set available_coins=available_coins-v_budget,
    reserved_coins=reserved_coins+v_budget,updated_at=now() where user_id=v_user;
  insert into public.coin_tool_sessions(user_id,tool_key,rate_coins_per_minute,
    reserved_budget_coins,ends_at,idempotency_key)
    values(v_user,p_tool_key,v_rate,v_budget,now()+make_interval(mins=>p_max_minutes),p_idempotency_key)
    returning * into v_session;
  insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id,metadata)
    values(v_user,'session-reserve:'||v_session.id::text,'session_reserve','mixed',v_budget,
      p_tool_key,jsonb_build_object('max_minutes',p_max_minutes,'rate',v_rate));
  return jsonb_build_object('session_id',v_session.id,'status','active',
    'rate_coins_per_minute',v_rate,'reserved_budget_coins',v_budget,
    'ends_at',v_session.ends_at);
end; $$;

-- Tick: database clock determines full minutes elapsed. Repeated calls are safe.
create or replace function public.coin_tick_tool_session(p_session_id uuid)
returns jsonb language plpgsql security definer set search_path = public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_session public.coin_tool_sessions%rowtype;
  v_wallet public.coin_wallets%rowtype;
  v_now timestamptz := now();
  v_target_minutes integer;
  v_delta_minutes integer;
  v_charge bigint;
  v_release bigint;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select * into v_session from public.coin_tool_sessions
    where id=p_session_id and user_id=v_user for update;
  if not found then raise exception 'Session not found'; end if;
  if v_session.status <> 'active' then
    return jsonb_build_object('session_id',p_session_id,'status',v_session.status,
      'charged_coins',v_session.charged_coins,'idempotent_replay',true);
  end if;
  select * into v_wallet from public.coin_wallets where user_id=v_user for update;
  v_target_minutes := least(
    floor(extract(epoch from (least(v_now,v_session.ends_at)-v_session.started_at))/60)::integer,
    (v_session.reserved_budget_coins / v_session.rate_coins_per_minute)::integer
  );
  v_delta_minutes := greatest(0,v_target_minutes-v_session.billed_minutes);
  v_charge := v_delta_minutes * v_session.rate_coins_per_minute;
  if v_charge > 0 then
    update public.coin_wallets set reserved_coins=reserved_coins-v_charge,updated_at=now()
      where user_id=v_user;
    update public.coin_tool_sessions set billed_minutes=billed_minutes+v_delta_minutes,
      charged_coins=charged_coins+v_charge,last_tick_at=v_now where id=p_session_id;
    insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id,metadata)
      values(v_user,'session-charge:'||p_session_id::text||':'||v_target_minutes::text,
        'session_charge','mixed',v_charge,p_session_id::text,
        jsonb_build_object('billed_minutes',v_target_minutes));
  end if;
  select * into v_session from public.coin_tool_sessions where id=p_session_id;
  if v_now >= v_session.ends_at or v_session.charged_coins >= v_session.reserved_budget_coins then
    v_release := v_session.reserved_budget_coins-v_session.charged_coins;
    if v_release > 0 then
      update public.coin_wallets set reserved_coins=reserved_coins-v_release,
        available_coins=available_coins+v_release,updated_at=now() where user_id=v_user;
      insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
        values(v_user,'session-release:'||p_session_id::text,'session_release','mixed',v_release,p_session_id::text);
    end if;
    update public.coin_tool_sessions set status='expired',ended_at=v_now where id=p_session_id;
  end if;
  select * into v_session from public.coin_tool_sessions where id=p_session_id;
  select * into v_wallet from public.coin_wallets where user_id=v_user;
  return jsonb_build_object('session_id',p_session_id,'status',v_session.status,
    'billed_minutes',v_session.billed_minutes,'charged_coins',v_session.charged_coins,
    'released_coins',v_session.reserved_budget_coins-v_session.charged_coins,
    'available_coins',v_wallet.available_coins);
end; $$;

-- Stop: bill any completed minutes, then unlock all unused reserved coins.
create or replace function public.coin_stop_tool_session(p_session_id uuid)
returns jsonb language plpgsql security definer set search_path = public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_tick jsonb;
  v_session public.coin_tool_sessions%rowtype;
  v_wallet public.coin_wallets%rowtype;
  v_release bigint;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  v_tick := public.coin_tick_tool_session(p_session_id);
  select * into v_session from public.coin_tool_sessions
    where id=p_session_id and user_id=v_user for update;
  if v_session.status='active' then
    v_release := v_session.reserved_budget_coins-v_session.charged_coins;
    update public.coin_wallets set reserved_coins=reserved_coins-v_release,
      available_coins=available_coins+v_release,updated_at=now() where user_id=v_user;
    if v_release > 0 then
      insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
        values(v_user,'session-release:'||p_session_id::text,'session_release','mixed',v_release,p_session_id::text);
    end if;
    update public.coin_tool_sessions set status='ended',ended_at=now() where id=p_session_id;
  end if;
  select * into v_session from public.coin_tool_sessions where id=p_session_id;
  select * into v_wallet from public.coin_wallets where user_id=v_user;
  return jsonb_build_object('session_id',p_session_id,'status',v_session.status,
    'billed_minutes',v_session.billed_minutes,'charged_coins',v_session.charged_coins,
    'available_coins',v_wallet.available_coins);
end; $$;

revoke all on function public.coin_start_tool_session(uuid,text,integer) from public;
revoke all on function public.coin_tick_tool_session(uuid) from public;
revoke all on function public.coin_stop_tool_session(uuid) from public;
grant execute on function public.coin_start_tool_session(uuid,text,integer) to authenticated;
grant execute on function public.coin_tick_tool_session(uuid) to authenticated;
grant execute on function public.coin_stop_tool_session(uuid) to authenticated;

-- Production must schedule coin_tick_tool_session for active sessions and expire
-- abandoned sessions at ends_at. The tool server, not the browser, must stop sessions
-- when the actual paid tool process ends. Do not rely on a client-only timer.
