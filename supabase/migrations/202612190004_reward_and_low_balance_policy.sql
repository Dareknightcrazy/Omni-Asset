-- Customer-friendly default reward policy. Safe to re-run.
-- Rewards are enabled only after this migration is deliberately applied.
update public.coin_reward_policy
set daily_login_coins = 5,
    streak_bonus_coins = 20,
    streak_days = 7,
    enabled = true,
    updated_at = now()
where id = true;
