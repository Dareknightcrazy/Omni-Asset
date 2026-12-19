-- Exact coin-bucket accounting.
-- Promotional sources (daily/login/welcome/streak/recharge bonuses) are spendable in tools,
-- but NEVER transferable. Purchased base coins and received P2P coins are transferable.
-- This migration fails closed for legacy wallets until their bucket balances are reconciled.

alter table public.coin_wallets
  add column if not exists reserved_purchased_coins bigint not null default 0,
  add column if not exists reserved_promotional_coins bigint not null default 0,
  add column if not exists reserved_received_coins bigint not null default 0,
  add column if not exists bucket_accounting_ready boolean not null default true;

alter table public.coin_wallets
  add constraint coin_wallet_reserved_purchased_nonnegative check (reserved_purchased_coins >= 0),
  add constraint coin_wallet_reserved_promotional_nonnegative check (reserved_promotional_coins >= 0),
  add constraint coin_wallet_reserved_received_nonnegative check (reserved_received_coins >= 0);

-- Existing non-empty wallets cannot be safely reconstructed from the old mixed-bucket ledger.
update public.coin_wallets
set bucket_accounting_ready = false
where available_coins <> 0 or reserved_coins <> 0
   or purchased_coins <> 0 or promotional_coins <> 0
   or coalesce(received_coins,0) <> 0;

-- New empty wallets are fully reconciled by definition.
update public.coin_wallets
set bucket_accounting_ready = true
where available_coins = 0 and reserved_coins = 0
  and purchased_coins = 0 and promotional_coins = 0
  and coalesce(received_coins,0) = 0;

alter table public.coin_tool_usages
  add column if not exists reserved_purchased_coins bigint not null default 0,
  add column if not exists reserved_promotional_coins bigint not null default 0,
  add column if not exists reserved_received_coins bigint not null default 0;

alter table public.coin_tool_sessions
  add column if not exists reserved_purchased_coins bigint not null default 0,
  add column if not exists reserved_promotional_coins bigint not null default 0,
  add column if not exists reserved_received_coins bigint not null default 0,
  add column if not exists charged_purchased_coins bigint not null default 0,
  add column if not exists charged_promotional_coins bigint not null default 0,
  add column if not exists charged_received_coins bigint not null default 0;

alter table public.coin_ledger drop constraint if exists coin_ledger_event_type_check;
alter table public.coin_ledger add constraint coin_ledger_event_type_check
  check (event_type in (
    'purchase_credit','daily_reward','streak_reward','welcome_spin',
    'reserve','spend','refund','admin_adjustment','p2p_sent','p2p_received',
    'session_reserve','session_charge','session_release'
  ));
alter table public.coin_ledger drop constraint if exists coin_ledger_bucket_check;
alter table public.coin_ledger add constraint coin_ledger_bucket_check
  check (bucket in ('purchased','promotional','received','mixed'));

-- Reserve promotional first (including login/welcome/streak/recharge bonus),
-- then purchased, then received. The allocation is persisted per request.
create or replace function public.coin_reserve_tool_usage(p_request_id uuid, p_tool_key text)
returns jsonb language plpgsql security definer set search_path = public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_cost bigint;
  v_enabled boolean;
  v_wallet public.coin_wallets%rowtype;
  v_usage public.coin_tool_usages%rowtype;
  v_promo bigint;
  v_purchased bigint;
  v_received bigint;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_request_id is null or p_tool_key is null then raise exception 'Request ID and tool key are required'; end if;

  insert into public.coin_wallets(user_id) values(v_user) on conflict do nothing;
  select * into v_wallet from public.coin_wallets where user_id=v_user for update;

  select * into v_usage from public.coin_tool_usages
    where user_id=v_user and request_id=p_request_id;
  if found then
    if v_usage.tool_key <> p_tool_key then
      raise exception 'Idempotency key was already used for a different tool';
    end if;
    return jsonb_build_object('request_id',v_usage.request_id,'status',v_usage.status,
      'coin_cost',v_usage.coin_cost,'idempotent_replay',true);
  end if;

  if not v_wallet.bucket_accounting_ready then
    raise exception 'Wallet bucket accounting is pending reconciliation';
  end if;
  if v_wallet.available_coins <> v_wallet.purchased_coins + v_wallet.promotional_coins + coalesce(v_wallet.received_coins,0) then
    raise exception 'Wallet bucket totals do not reconcile';
  end if;

  select coin_cost,enabled into v_cost,v_enabled
    from public.coin_tool_catalog where tool_key=p_tool_key;
  if not found or not v_enabled then raise exception 'Tool is unavailable'; end if;

  if v_wallet.available_coins < v_cost then raise exception 'Insufficient coins'; end if;

  v_promo := least(v_wallet.promotional_coins,v_cost);
  v_purchased := least(v_wallet.purchased_coins,v_cost-v_promo);
  v_received := v_cost-v_promo-v_purchased;

  update public.coin_wallets set
    available_coins=available_coins-v_cost,
    promotional_coins=promotional_coins-v_promo,
    purchased_coins=purchased_coins-v_purchased,
    received_coins=coalesce(received_coins,0)-v_received,
    reserved_coins=reserved_coins+v_cost,
    reserved_promotional_coins=reserved_promotional_coins+v_promo,
    reserved_purchased_coins=reserved_purchased_coins+v_purchased,
    reserved_received_coins=reserved_received_coins+v_received,
    updated_at=now()
  where user_id=v_user;

  insert into public.coin_tool_usages(user_id,request_id,tool_key,coin_cost,
    reserved_purchased_coins,reserved_promotional_coins,reserved_received_coins)
  values(v_user,p_request_id,p_tool_key,v_cost,v_purchased,v_promo,v_received);

  if v_promo>0 then
    insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
    values(v_user,'reserve:'||p_request_id::text||':promotional','reserve','promotional',v_promo,p_tool_key);
  end if;
  if v_purchased>0 then
    insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
    values(v_user,'reserve:'||p_request_id::text||':purchased','reserve','purchased',v_purchased,p_tool_key);
  end if;
  if v_received>0 then
    insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
    values(v_user,'reserve:'||p_request_id::text||':received','reserve','received',v_received,p_tool_key);
  end if;

  return jsonb_build_object('request_id',p_request_id,'status','reserved','coin_cost',v_cost,
    'promotional_reserved',v_promo,'purchased_reserved',v_purchased,'received_reserved',v_received);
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
  if not v_wallet.bucket_accounting_ready then raise exception 'Wallet bucket accounting is pending reconciliation'; end if;

  if p_success then
    update public.coin_wallets set
      reserved_coins=reserved_coins-v_usage.coin_cost,
      reserved_promotional_coins=reserved_promotional_coins-v_usage.reserved_promotional_coins,
      reserved_purchased_coins=reserved_purchased_coins-v_usage.reserved_purchased_coins,
      reserved_received_coins=reserved_received_coins-v_usage.reserved_received_coins,
      updated_at=now()
    where user_id=v_user;
    update public.coin_tool_usages set status='succeeded',completed_at=now() where id=v_usage.id;
    if v_usage.reserved_promotional_coins>0 then
      insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
      values(v_user,'spend:'||p_request_id::text||':promotional','spend','promotional',v_usage.reserved_promotional_coins,v_usage.tool_key);
    end if;
    if v_usage.reserved_purchased_coins>0 then
      insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
      values(v_user,'spend:'||p_request_id::text||':purchased','spend','purchased',v_usage.reserved_purchased_coins,v_usage.tool_key);
    end if;
    if v_usage.reserved_received_coins>0 then
      insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
      values(v_user,'spend:'||p_request_id::text||':received','spend','received',v_usage.reserved_received_coins,v_usage.tool_key);
    end if;
  else
    update public.coin_wallets set
      available_coins=available_coins+v_usage.coin_cost,
      reserved_coins=reserved_coins-v_usage.coin_cost,
      promotional_coins=promotional_coins+v_usage.reserved_promotional_coins,
      purchased_coins=purchased_coins+v_usage.reserved_purchased_coins,
      received_coins=coalesce(received_coins,0)+v_usage.reserved_received_coins,
      reserved_promotional_coins=reserved_promotional_coins-v_usage.reserved_promotional_coins,
      reserved_purchased_coins=reserved_purchased_coins-v_usage.reserved_purchased_coins,
      reserved_received_coins=reserved_received_coins-v_usage.reserved_received_coins,
      updated_at=now()
    where user_id=v_user;
    update public.coin_tool_usages set status='refunded',completed_at=now() where id=v_usage.id;
    if v_usage.reserved_promotional_coins>0 then
      insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
      values(v_user,'refund:'||p_request_id::text||':promotional','refund','promotional',v_usage.reserved_promotional_coins,v_usage.tool_key);
    end if;
    if v_usage.reserved_purchased_coins>0 then
      insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
      values(v_user,'refund:'||p_request_id::text||':purchased','refund','purchased',v_usage.reserved_purchased_coins,v_usage.tool_key);
    end if;
    if v_usage.reserved_received_coins>0 then
      insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
      values(v_user,'refund:'||p_request_id::text||':received','refund','received',v_usage.reserved_received_coins,v_usage.tool_key);
    end if;
  end if;

  select * into v_wallet from public.coin_wallets where user_id=v_user;
  return jsonb_build_object('request_id',p_request_id,
    'status',case when p_success then 'succeeded' else 'refunded' end,
    'available_coins',v_wallet.available_coins,'reserved_coins',v_wallet.reserved_coins,
    'promotional_coins',v_wallet.promotional_coins,'purchased_coins',v_wallet.purchased_coins,
    'received_coins',v_wallet.received_coins);
end; $$;

-- Session allocation is recorded once at start, then charged from those exact reserved buckets.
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
  v_promo bigint;
  v_purchased bigint;
  v_received bigint;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_idempotency_key is null or p_tool_key is null then raise exception 'Session key and tool key are required'; end if;
  if p_max_minutes is null or p_max_minutes<1 or p_max_minutes>240 then
    raise exception 'Session duration must be between 1 and 240 minutes';
  end if;

  insert into public.coin_wallets(user_id) values(v_user) on conflict do nothing;
  select * into v_wallet from public.coin_wallets where user_id=v_user for update;
  select * into v_session from public.coin_tool_sessions
    where user_id=v_user and idempotency_key=p_idempotency_key;
  if found then
    if v_session.tool_key<>p_tool_key or
       v_session.reserved_budget_coins<>(select session_rate_coins_per_minute*p_max_minutes from public.coin_tool_catalog where tool_key=p_tool_key) then
      raise exception 'Session idempotency key reused with different parameters';
    end if;
    return jsonb_build_object('session_id',v_session.id,'status',v_session.status,
      'reserved_budget_coins',v_session.reserved_budget_coins,'idempotent_replay',true);
  end if;
  if not v_wallet.bucket_accounting_ready then raise exception 'Wallet bucket accounting is pending reconciliation'; end if;
  if v_wallet.available_coins <> v_wallet.purchased_coins+v_wallet.promotional_coins+coalesce(v_wallet.received_coins,0) then
    raise exception 'Wallet bucket totals do not reconcile';
  end if;

  select session_rate_coins_per_minute,enabled into v_rate,v_enabled
    from public.coin_tool_catalog where tool_key=p_tool_key;
  if not found or not v_enabled or v_rate is null then raise exception 'Metered session is unavailable'; end if;
  v_budget:=v_rate*p_max_minutes;
  if v_wallet.available_coins<v_budget then raise exception 'Insufficient coins for selected session budget'; end if;

  v_promo:=least(v_wallet.promotional_coins,v_budget);
  v_purchased:=least(v_wallet.purchased_coins,v_budget-v_promo);
  v_received:=v_budget-v_promo-v_purchased;

  update public.coin_wallets set
    available_coins=available_coins-v_budget,
    promotional_coins=promotional_coins-v_promo,
    purchased_coins=purchased_coins-v_purchased,
    received_coins=coalesce(received_coins,0)-v_received,
    reserved_coins=reserved_coins+v_budget,
    reserved_promotional_coins=reserved_promotional_coins+v_promo,
    reserved_purchased_coins=reserved_purchased_coins+v_purchased,
    reserved_received_coins=reserved_received_coins+v_received,
    updated_at=now()
  where user_id=v_user;

  insert into public.coin_tool_sessions(user_id,tool_key,rate_coins_per_minute,
    reserved_budget_coins,ends_at,idempotency_key,
    reserved_purchased_coins,reserved_promotional_coins,reserved_received_coins)
  values(v_user,p_tool_key,v_rate,v_budget,now()+make_interval(mins=>p_max_minutes),
    p_idempotency_key,v_purchased,v_promo,v_received)
  returning * into v_session;

  if v_promo>0 then
    insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
    values(v_user,'session-reserve:'||v_session.id::text||':promotional','session_reserve','promotional',v_promo,p_tool_key);
  end if;
  if v_purchased>0 then
    insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
    values(v_user,'session-reserve:'||v_session.id::text||':purchased','session_reserve','purchased',v_purchased,p_tool_key);
  end if;
  if v_received>0 then
    insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
    values(v_user,'session-reserve:'||v_session.id::text||':received','session_reserve','received',v_received,p_tool_key);
  end if;

  return jsonb_build_object('session_id',v_session.id,'status','active',
    'rate_coins_per_minute',v_rate,'reserved_budget_coins',v_budget,'ends_at',v_session.ends_at,
    'promotional_reserved',v_promo,'purchased_reserved',v_purchased,'received_reserved',v_received);
end; $$;

create or replace function public.coin_tick_tool_session(p_session_id uuid)
returns jsonb language plpgsql security definer set search_path = public, auth
as $$
declare
  v_user uuid:=auth.uid();
  v_session public.coin_tool_sessions%rowtype;
  v_wallet public.coin_wallets%rowtype;
  v_now timestamptz:=now();
  v_target integer;
  v_delta integer;
  v_charge bigint;
  v_promo bigint;
  v_purchased bigint;
  v_received bigint;
  v_release bigint;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select * into v_session from public.coin_tool_sessions
    where id=p_session_id and user_id=v_user for update;
  if not found then raise exception 'Session not found'; end if;
  if v_session.status<>'active' then
    return jsonb_build_object('session_id',p_session_id,'status',v_session.status,
      'charged_coins',v_session.charged_coins,'idempotent_replay',true);
  end if;
  select * into v_wallet from public.coin_wallets where user_id=v_user for update;
  if not v_wallet.bucket_accounting_ready then raise exception 'Wallet bucket accounting is pending reconciliation'; end if;

  v_target:=least(floor(extract(epoch from (least(v_now,v_session.ends_at)-v_session.started_at))/60)::integer,
    (v_session.reserved_budget_coins/v_session.rate_coins_per_minute)::integer);
  v_delta:=greatest(0,v_target-v_session.billed_minutes);
  v_charge:=v_delta*v_session.rate_coins_per_minute;

  if v_charge>0 then
    v_promo:=least(v_session.reserved_promotional_coins-v_session.charged_promotional_coins,v_charge);
    v_purchased:=least(v_session.reserved_purchased_coins-v_session.charged_purchased_coins,v_charge-v_promo);
    v_received:=v_charge-v_promo-v_purchased;

    update public.coin_wallets set
      reserved_coins=reserved_coins-v_charge,
      reserved_promotional_coins=reserved_promotional_coins-v_promo,
      reserved_purchased_coins=reserved_purchased_coins-v_purchased,
      reserved_received_coins=reserved_received_coins-v_received,
      updated_at=now()
    where user_id=v_user;

    update public.coin_tool_sessions set billed_minutes=billed_minutes+v_delta,
      charged_coins=charged_coins+v_charge,
      charged_promotional_coins=charged_promotional_coins+v_promo,
      charged_purchased_coins=charged_purchased_coins+v_purchased,
      charged_received_coins=charged_received_coins+v_received,
      last_tick_at=v_now
    where id=p_session_id;

    if v_promo>0 then
      insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
      values(v_user,'session-charge:'||p_session_id::text||':'||v_target||':promotional','session_charge','promotional',v_promo,p_session_id::text);
    end if;
    if v_purchased>0 then
      insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
      values(v_user,'session-charge:'||p_session_id::text||':'||v_target||':purchased','session_charge','purchased',v_purchased,p_session_id::text);
    end if;
    if v_received>0 then
      insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
      values(v_user,'session-charge:'||p_session_id::text||':'||v_target||':received','session_charge','received',v_received,p_session_id::text);
    end if;
  end if;

  select * into v_session from public.coin_tool_sessions where id=p_session_id;
  if v_now>=v_session.ends_at or v_session.charged_coins>=v_session.reserved_budget_coins then
    v_release:=v_session.reserved_budget_coins-v_session.charged_coins;
    if v_release>0 then
      update public.coin_wallets set
        reserved_coins=reserved_coins-v_release,
        available_coins=available_coins+v_release,
        promotional_coins=promotional_coins+(v_session.reserved_promotional_coins-v_session.charged_promotional_coins),
        purchased_coins=purchased_coins+(v_session.reserved_purchased_coins-v_session.charged_purchased_coins),
        received_coins=coalesce(received_coins,0)+(v_session.reserved_received_coins-v_session.charged_received_coins),
        reserved_promotional_coins=reserved_promotional_coins-(v_session.reserved_promotional_coins-v_session.charged_promotional_coins),
        reserved_purchased_coins=reserved_purchased_coins-(v_session.reserved_purchased_coins-v_session.charged_purchased_coins),
        reserved_received_coins=reserved_received_coins-(v_session.reserved_received_coins-v_session.charged_received_coins),
        updated_at=now()
      where user_id=v_user;
      if v_session.reserved_promotional_coins>v_session.charged_promotional_coins then
        insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
        values(v_user,'session-release:'||p_session_id::text||':promotional','session_release','promotional',
          v_session.reserved_promotional_coins-v_session.charged_promotional_coins,p_session_id::text);
      end if;
      if v_session.reserved_purchased_coins>v_session.charged_purchased_coins then
        insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
        values(v_user,'session-release:'||p_session_id::text||':purchased','session_release','purchased',
          v_session.reserved_purchased_coins-v_session.charged_purchased_coins,p_session_id::text);
      end if;
      if v_session.reserved_received_coins>v_session.charged_received_coins then
        insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
        values(v_user,'session-release:'||p_session_id::text||':received','session_release','received',
          v_session.reserved_received_coins-v_session.charged_received_coins,p_session_id::text);
      end if;
    end if;
    update public.coin_tool_sessions set status='expired',ended_at=v_now where id=p_session_id;
  end if;

  select * into v_session from public.coin_tool_sessions where id=p_session_id;
  select * into v_wallet from public.coin_wallets where user_id=v_user;
  return jsonb_build_object('session_id',p_session_id,'status',v_session.status,
    'billed_minutes',v_session.billed_minutes,'charged_coins',v_session.charged_coins,
    'available_coins',v_wallet.available_coins,'reserved_coins',v_wallet.reserved_coins);
end; $$;

create or replace function public.coin_stop_tool_session(p_session_id uuid)
returns jsonb language plpgsql security definer set search_path = public, auth
as $function$
declare
  v_user uuid:=auth.uid();
  v_tick jsonb;
  v_session public.coin_tool_sessions%rowtype;
  v_release bigint;
  v_release_promo bigint;
  v_release_purchased bigint;
  v_release_received bigint;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  v_tick:=public.coin_tick_tool_session(p_session_id);
  select * into v_session from public.coin_tool_sessions
    where id=p_session_id and user_id=v_user for update;
  if not found then raise exception 'Session not found'; end if;

  if v_session.status='active' then
    v_release_promo:=v_session.reserved_promotional_coins-v_session.charged_promotional_coins;
    v_release_purchased:=v_session.reserved_purchased_coins-v_session.charged_purchased_coins;
    v_release_received:=v_session.reserved_received_coins-v_session.charged_received_coins;
    v_release:=v_release_promo+v_release_purchased+v_release_received;

    if v_release>0 then
      update public.coin_wallets set
        reserved_coins=reserved_coins-v_release,
        available_coins=available_coins+v_release,
        promotional_coins=promotional_coins+v_release_promo,
        purchased_coins=purchased_coins+v_release_purchased,
        received_coins=coalesce(received_coins,0)+v_release_received,
        reserved_promotional_coins=reserved_promotional_coins-v_release_promo,
        reserved_purchased_coins=reserved_purchased_coins-v_release_purchased,
        reserved_received_coins=reserved_received_coins-v_release_received,
        updated_at=now()
      where user_id=v_user;

      if v_release_promo>0 then
        insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
        values(v_user,'session-release:'||p_session_id::text||':promotional','session_release','promotional',v_release_promo,p_session_id::text);
      end if;
      if v_release_purchased>0 then
        insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
        values(v_user,'session-release:'||p_session_id::text||':purchased','session_release','purchased',v_release_purchased,p_session_id::text);
      end if;
      if v_release_received>0 then
        insert into public.coin_ledger(user_id,event_key,event_type,bucket,amount,reference_id)
        values(v_user,'session-release:'||p_session_id::text||':received','session_release','received',v_release_received,p_session_id::text);
      end if;
    end if;
    update public.coin_tool_sessions set status='ended',ended_at=now() where id=p_session_id;
  end if;

  select * into v_session from public.coin_tool_sessions where id=p_session_id;
  return jsonb_build_object('session_id',p_session_id,'status',v_session.status,
    'billed_minutes',v_session.billed_minutes,'charged_coins',v_session.charged_coins,
    'released_coins',v_release);
end; $function$;

-- Revoke PUBLIC execute; authenticated users may call only their own security-definer RPCs.
revoke all on function public.coin_reserve_tool_usage(uuid,text) from public;
revoke all on function public.coin_complete_tool_usage(uuid,boolean) from public;
revoke all on function public.coin_start_tool_session(uuid,text,integer) from public;
revoke all on function public.coin_tick_tool_session(uuid) from public;
revoke all on function public.coin_stop_tool_session(uuid) from public;
grant execute on function public.coin_reserve_tool_usage(uuid,text) to authenticated;
grant execute on function public.coin_complete_tool_usage(uuid,boolean) to authenticated;
grant execute on function public.coin_start_tool_session(uuid,text,integer) to authenticated;
grant execute on function public.coin_tick_tool_session(uuid) to authenticated;
grant execute on function public.coin_stop_tool_session(uuid) to authenticated;

-- An operator must reconcile legacy balances from verifiable payment/reward/transfer records.
-- Only then may a wallet's bucket_accounting_ready be set true by trusted administration.
-- P2P's separate global approval gate remains closed until the full audit and test suite pass.
