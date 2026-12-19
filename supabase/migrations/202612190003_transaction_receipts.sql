-- Detailed, user-visible receipts for fixed tool usage and metered sessions.
-- Apply after the universal wallet and metered session migrations.

create table if not exists public.coin_transaction_receipts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  receipt_key text not null,
  source_type text not null check (source_type in ('report_download','tool_usage','metered_session','topup','daily_reward','streak_reward')),
  source_id text not null,
  description text not null,
  status text not null check (status in ('reserved','completed','refunded','released','credited')),
  currency_code char(3) not null default 'INR',
  gross_coins bigint not null default 0 check (gross_coins >= 0),
  purchased_coins_used bigint not null default 0 check (purchased_coins_used >= 0),
  promotional_coins_used bigint not null default 0 check (promotional_coins_used >= 0),
  free_report_credits_used integer not null default 0 check (free_report_credits_used >= 0),
  bonus_coins_earned bigint not null default 0 check (bonus_coins_earned >= 0),
  discount_paise bigint not null default 0 check (discount_paise >= 0),
  locked_coins bigint not null default 0 check (locked_coins >= 0),
  charged_coins bigint not null default 0 check (charged_coins >= 0),
  released_coins bigint not null default 0 check (released_coins >= 0),
  amount_paid_paise bigint not null default 0 check (amount_paid_paise >= 0),
  unit_rate_coins bigint,
  billed_minutes integer not null default 0 check (billed_minutes >= 0),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  completed_at timestamptz,
  unique(user_id, receipt_key)
);

alter table public.coin_transaction_receipts enable row level security;
create policy "users read own transaction receipts" on public.coin_transaction_receipts
  for select using (auth.uid() = user_id);

-- Build a session receipt from the authoritative metered session record.
create or replace function public.coin_get_session_receipt(p_session_id uuid)
returns jsonb language plpgsql security definer set search_path = public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_session public.coin_tool_sessions%rowtype;
  v_receipt public.coin_transaction_receipts%rowtype;
  v_value_paise bigint;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select * into v_session from public.coin_tool_sessions
    where id=p_session_id and user_id=v_user;
  if not found then raise exception 'Session not found'; end if;

  v_value_paise := v_session.charged_coins; -- At proposed INR denomination: 1 coin = 1 paise.
  insert into public.coin_transaction_receipts(
    user_id,receipt_key,source_type,source_id,description,status,
    locked_coins,charged_coins,released_coins,unit_rate_coins,billed_minutes,
    completed_at,metadata
  ) values (
    v_user,'session:'||v_session.id::text,'metered_session',v_session.id::text,
    'Metered tool session: '||v_session.tool_key,
    case when v_session.status='active' then 'reserved'
         when v_session.status='ended' then 'completed'
         when v_session.status='expired' then 'completed'
         else 'released' end,
    v_session.reserved_budget_coins,v_session.charged_coins,
    greatest(0,v_session.reserved_budget_coins-v_session.charged_coins),
    v_session.rate_coins_per_minute,v_session.billed_minutes,
    v_session.ended_at,
    jsonb_build_object(
      'tool_key',v_session.tool_key,
      'rate_coins_per_minute',v_session.rate_coins_per_minute,
      'estimated_inr_value_paise',v_value_paise,
      'bonus_coins_used',0,
      'note','Coin denomination value only; not a cash refund or cash discount.'
    )
  ) on conflict(user_id,receipt_key) do update set
    status=excluded.status,locked_coins=excluded.locked_coins,
    charged_coins=excluded.charged_coins,released_coins=excluded.released_coins,
    billed_minutes=excluded.billed_minutes,completed_at=excluded.completed_at,
    metadata=excluded.metadata
  returning * into v_receipt;

  return jsonb_build_object(
    'receipt_id',v_receipt.id,'source_type',v_receipt.source_type,
    'description',v_receipt.description,'status',v_receipt.status,
    'locked_coins',v_receipt.locked_coins,'charged_coins',v_receipt.charged_coins,
    'released_coins',v_receipt.released_coins,'rate_coins_per_minute',v_receipt.unit_rate_coins,
    'billed_minutes',v_receipt.billed_minutes,
    'estimated_value_inr',round(v_receipt.charged_coins::numeric/100,2),
    'bonus_coins_earned',v_receipt.bonus_coins_earned,
    'discount_inr',round(v_receipt.discount_paise::numeric/100,2),
    'amount_paid_inr',round(v_receipt.amount_paid_paise::numeric/100,2),
    'metadata',v_receipt.metadata
  );
end; $$;

revoke all on function public.coin_get_session_receipt(uuid) from public;
grant execute on function public.coin_get_session_receipt(uuid) to authenticated;
