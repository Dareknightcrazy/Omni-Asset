import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

const config = window.OMNI_SUPABASE_CONFIG || {};
const $ = (id) => document.getElementById(id);
const status = $("connectionStatus");
const authPanel = $("authPanel");
const dashboard = $("dashboard");
let supabase = null;
let currentOmniId = "";

function message(id, text, isError = false) {
  const node = $(id);
  node.textContent = text;
  node.style.color = isError ? "#ff9b9b" : "#9aabc4";
}
function setBusy(button, busy, label) {
  button.disabled = busy;
  if (label) button.textContent = label;
}
function showSignedOut() {
  authPanel.classList.remove("hidden");
  dashboard.classList.add("hidden");
}
function showSignedIn(user) {
  authPanel.classList.add("hidden");
  dashboard.classList.remove("hidden");
  $("userEmail").textContent = user.email || "Omni-Asset member";
}
function coins(value) {
  return Number(value || 0).toLocaleString("en-IN");
}
async function loadWallet(user) {
  const { data, error } = await supabase.from("coin_wallets")
    .select("available_coins,purchased_coins,promotional_coins,received_coins")
    .eq("user_id", user.id).maybeSingle();
  if (error) throw error;
  const wallet = data || {};
  $("availableCoins").textContent = coins(wallet.available_coins);
  $("promotionalCoins").textContent = coins(wallet.promotional_coins);
  $("purchasedCoins").textContent = coins(wallet.purchased_coins);
  $("receivedCoins").textContent = coins(wallet.received_coins);
  const { data: profile, error: profileError } = await supabase.from("omni_user_profiles")
    .select("public_id").eq("user_id", user.id).maybeSingle();
  if (profileError) throw profileError;
  currentOmniId = profile?.public_id || "";
  $("omniId").textContent = currentOmniId || "Profile not created yet";
  $("copyOmniId").disabled = !currentOmniId;
  const { data: activity, error: activityError } = await supabase.from("coin_ledger")\n    .select("event_type,bucket,amount,created_at,reference_id")\n    .eq("user_id", user.id).order("created_at", { ascending: false }).limit(12);\n  if (activityError) throw activityError;\n  const activityList = $("activityList");\n  activityList.replaceChildren();\n  if (!activity?.length) {\n    const empty = document.createElement("p"); empty.textContent = "No wallet activity yet."; activityList.append(empty);\n  } else {\n    for (const entry of activity) {\n      const row = document.createElement("div"); row.className = "activity-row";\n      const detail = document.createElement("span"); detail.textContent = `${entry.event_type.replaceAll("_", " ")} · ${entry.bucket}`;\n      const amount = document.createElement("strong"); amount.textContent = `${coins(entry.amount)} coins`;\n      const date = document.createElement("small"); date.textContent = new Date(entry.created_at).toLocaleString();\n      row.append(detail, amount, date); activityList.append(row);\n    }\n  }\n  const { data: spin, error: spinError } = await supabase.from("coin_welcome_spin_claims")
    .select("reward_coins").eq("user_id", user.id).maybeSingle();
  if (spinError) throw spinError;
  $("spinButton").disabled = Boolean(spin);
  if (spin) {
    $("wheelResult").textContent = coins(spin.reward_coins);
    message("spinMessage", "Welcome spin already claimed.");
  }
}
async function refresh() {
  const { data: { user }, error } = await supabase.auth.getUser();
  if (error) throw error;
  if (!user) return showSignedOut();
  showSignedIn(user);
  await loadWallet(user);
}
async function callRpc(name) {
  const { data, error } = await supabase.rpc(name);
  if (error) throw error;
  return data;
}

if (!config.url || !config.anonKey) {
  status.textContent = "Supabase setup required";
  message("authMessage", "Wallet sign-in is not connected yet. Supabase project URL and public anon key must be configured first.", true);
  $("signInButton").disabled = true;
} else {
  supabase = createClient(config.url, config.anonKey, {
    auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true }
  });
  status.textContent = "Secure connection configured";
  $("signInForm").addEventListener("submit", async (event) => {
    event.preventDefault();
    const button = $("signInButton");
    setBusy(button, true, "Sending link…");
    try {
      const email = $("email").value.trim();
      const { error } = await supabase.auth.signInWithOtp({
        email,
        options: { emailRedirectTo: window.location.href.split("#")[0] }
      });
      if (error) throw error;
      message("authMessage", "Sign-in link sent. Check your email and open the link on this device.");
    } catch (error) {
      message("authMessage", error.message || "Could not send sign-in link.", true);
    } finally {
      setBusy(button, false, "Email me a sign-in link");
    }
  });
  $("signOutButton").addEventListener("click", async () => {
    const { error } = await supabase.auth.signOut();
    if (error) message("authMessage", error.message, true);
    else showSignedOut();
  });
  $("dailyRewardButton").addEventListener("click", async () => {
    const button = $("dailyRewardButton");
    setBusy(button, true, "Claiming…");
    try {
      const result = await callRpc("coin_claim_daily_reward");
      message("dailyMessage", result.claimed
        ? `Claimed ${coins(result.daily_coins)} daily coins + ${coins(result.streak_bonus)} streak bonus. Current balance: ${coins(result.available_coins)}.`
        : "Today's reward has already been claimed.");
      const { data: { user } } = await supabase.auth.getUser();
      await loadWallet(user);
    } catch (error) {
      message("dailyMessage", error.message || "Reward could not be claimed.", true);
    } finally {
      setBusy(button, false, "Claim daily reward");
    }
  });
  $("spinButton").addEventListener("click", async () => {
    const button = $("spinButton");
    setBusy(button, true, "Spinning…");
    try {
      const result = await callRpc("coin_claim_welcome_spin");
      $("wheelResult").textContent = coins(result.reward_coins);
      message("spinMessage", `Server-confirmed reward: ${coins(result.reward_coins)} coins.`);
      const { data: { user } } = await supabase.auth.getUser();
      await loadWallet(user);
    } catch (error) {
      message("spinMessage", error.message || "Welcome spin could not be claimed.", true);
    } finally {
      setBusy(button, false, "Spin welcome wheel");
    }
  });
  $("copyOmniId").addEventListener("click", async () => {
    if (!currentOmniId) return;
    try {
      await navigator.clipboard.writeText(currentOmniId);
      $("copyOmniId").textContent = "Copied";
    } catch {
      message("dailyMessage", "Copy unavailable in this browser. Select the Omni ID manually.", true);
    }
  });
  supabase.auth.onAuthStateChange((_event, session) => {
    if (!session) showSignedOut();
    else {
      showSignedIn(session.user);
      setTimeout(() => loadWallet(session.user).catch(error => message("dailyMessage", error.message, true)), 0);
    }
  });
  refresh().catch(error => {
    status.textContent = "Connection error";
    message("authMessage", error.message || "Could not initialize wallet.", true);
  });
}
