/**
 * What the AI costs: token counts for every OpenAI call, by day, endpoint
 * and model, kept in D1 for the cost dashboard (GET /admin/usage), and a
 * daily token cap per device so one device can't run up the bill.
 *
 * Only counts are stored, never text. Devices are a hash of the session
 * subject (as in gaps.ts), so the dashboard can't tell who anyone is.
 */
import { sha256, textEncoder, toBase64Url } from "./encoding";

/** Subset of a D1 database we use. */
export interface UsageDatabase {
  prepare(query: string): UsageStatement;
}

export interface UsageStatement {
  bind(...values: unknown[]): UsageStatement;
  run(): Promise<{ meta: { changes?: number } }>;
  all<T = Record<string, unknown>>(): Promise<{ results: T[] }>;
}

/** OpenAI's `usage` for one call. */
export interface TokenUsage {
  prompt: number;
  /** Of `prompt`, served from OpenAI's prompt cache (billed at a discount). */
  cached: number;
  output: number;
}

/**
 * Tokens a device may use per UTC day before AI calls are refused. Far
 * above normal use: a 30-page book with pictures is ~130k, reading aloud
 * without photos ~60k a reading. It stops a runaway or abused device, not a
 * family reading a lot. Set DAILY_TOKEN_CAP in wrangler.toml to change it.
 */
export const DEFAULT_DAILY_TOKEN_CAP = 1_500_000;

/**
 * What one device may spend on AI per UTC day, in US dollars. A heavy
 * reading day (three new books and a few readings without a book) is about
 * $0.04; this stops a modified app or a runaway loop at about $4.50 a month.
 * Set DEVICE_DAILY_BUDGET in wrangler.toml to change it.
 */
export const DEFAULT_DEVICE_DAILY_BUDGET = 0.15;

/**
 * What one subscription may spend on AI per UTC month, in US dollars, all
 * its phones and its family's together: about what a yearly subscription
 * brings in after Apple's commission ($39.99 less 15%, a month's share). A
 * family of six who read every night spends about $3. Set
 * SUBSCRIPTION_MONTHLY_BUDGET in wrangler.toml to change it.
 */
export const DEFAULT_SUBSCRIPTION_MONTHLY_BUDGET = 3;

/** US dollars per million tokens: input, cached input, output. */
const PRICES: Record<string, { input: number; cached: number; output: number }> = {
  "gpt-4o-mini": { input: 0.15, cached: 0.075, output: 0.6 },
  "gpt-4.1-mini": { input: 0.4, cached: 0.1, output: 1.6 },
  "gpt-4.1-nano": { input: 0.1, cached: 0.025, output: 0.4 },
  "gpt-4.1": { input: 2, cached: 0.5, output: 8 },
  "gpt-4o": { input: 2.5, cached: 1.25, output: 10 },
  "gpt-6-luna": { input: 0.1, cached: 0.01, output: 0.5 },
  "gpt-5.6-luna": { input: 0.2, cached: 0.02, output: 1.2 },
};

/** Estimated cost in dollars, or null for a model without a known price. */
export function estimateCost(model: string, usage: TokenUsage, batch = false): number | null {
  const price = PRICES[model] ?? PRICES[model.replace(/-\d{4}-\d{2}-\d{2}$/, "")];
  if (!price) return null;
  const uncached = Math.max(0, usage.prompt - usage.cached);
  const cost = (uncached * price.input + usage.cached * price.cached + usage.output * price.output) / 1_000_000;
  return batch ? cost * BATCH_DISCOUNT : cost;
}

/** For a model without a known price: the dearer of the small models, so the budgets don't undercount. */
const FALLBACK_PRICE = PRICES["gpt-4.1-mini"];

/** What the entries cost, in millionths of a dollar (rounded up), for the budgets. */
export function costMicros(entries: UsageEntry[]): number {
  let dollars = 0;
  for (const { endpoint, model, usage } of entries) {
    const batch = isBatchEndpoint(endpoint);
    const known = estimateCost(model, usage, batch);
    if (known !== null) {
      dollars += known;
    } else {
      const uncached = Math.max(0, usage.prompt - usage.cached);
      const cost = (uncached * FALLBACK_PRICE.input + usage.cached * FALLBACK_PRICE.cached + usage.output * FALLBACK_PRICE.output) / 1_000_000;
      dollars += batch ? cost * BATCH_DISCOUNT : cost;
    }
  }
  return Math.ceil(dollars * 1_000_000);
}

/** OpenAI's Batch API costs half the list price. */
export const BATCH_DISCOUNT = 0.5;

/** Endpoints whose calls went through the Batch API end in "-batch". */
export function isBatchEndpoint(endpoint: string): boolean {
  return endpoint.endsWith("-batch");
}

const SCHEMA = [
  `CREATE TABLE IF NOT EXISTS usage_daily (
    day TEXT NOT NULL,
    endpoint TEXT NOT NULL,
    model TEXT NOT NULL,
    calls INTEGER NOT NULL,
    prompt_tokens INTEGER NOT NULL,
    cached_tokens INTEGER NOT NULL,
    output_tokens INTEGER NOT NULL,
    PRIMARY KEY (day, endpoint, model)
  )`,
  `CREATE TABLE IF NOT EXISTS usage_devices (
    day TEXT NOT NULL,
    device TEXT NOT NULL,
    calls INTEGER NOT NULL,
    tokens INTEGER NOT NULL,
    PRIMARY KEY (day, device)
  )`,
  // What each device spent per day, and each subscription per month, in
  // millionths of a dollar (the budgets). Subscriptions are App Store
  // original transaction ids, as in plans.ts.
  `CREATE TABLE IF NOT EXISTS usage_spend (
    day TEXT NOT NULL,
    device TEXT NOT NULL,
    micros INTEGER NOT NULL,
    PRIMARY KEY (day, device)
  )`,
  `CREATE TABLE IF NOT EXISTS usage_subscription_spend (
    month TEXT NOT NULL,
    subscription TEXT NOT NULL,
    micros INTEGER NOT NULL,
    PRIMARY KEY (month, subscription)
  )`,
];

const schemaReady = new WeakMap<UsageDatabase, Promise<void>>();

/** Creates the tables on first use, so deploying needs no migration step. */
function ensureSchema(db: UsageDatabase): Promise<void> {
  let ready = schemaReady.get(db);
  if (!ready) {
    ready = (async () => {
      for (const statement of SCHEMA) await db.prepare(statement).run();
    })();
    ready.catch(() => schemaReady.delete(db));
    schemaReady.set(db, ready);
  }
  return ready;
}

export function dayOf(now: Date): string {
  return now.toISOString().slice(0, 10);
}

export function monthOf(now: Date): string {
  return now.toISOString().slice(0, 7);
}

/** A device as the dashboard sees it: a short hash of its session subject. */
export async function deviceHash(subject: string): Promise<string> {
  return toBase64Url((await sha256(textEncoder.encode(`usage-device:${subject}`))).slice(0, 12));
}

export interface UsageEntry {
  endpoint: string;
  model: string;
  usage: TokenUsage;
}

/**
 * Adds one request's calls to the day's totals and to the device's, and
 * what they cost to the subscription the device reads with, if any.
 */
export async function recordUsage(
  db: UsageDatabase,
  entries: UsageEntry[],
  subject: string,
  now = new Date(),
  subscription: string | null = null,
): Promise<void> {
  if (entries.length === 0) return;
  await recordUsageForDevice(db, entries, await deviceHash(subject), now, subscription);
}

/**
 * The same, for a device known only by its hash (work done later, without
 * the device's session: the batch jobs of improve.ts).
 */
export async function recordUsageForDevice(
  db: UsageDatabase,
  entries: UsageEntry[],
  device: string,
  now = new Date(),
  subscription: string | null = null,
): Promise<void> {
  if (entries.length === 0) return;
  await ensureSchema(db);
  const day = dayOf(now);
  let tokens = 0;
  for (const { endpoint, model, usage } of entries) {
    tokens += usage.prompt + usage.output;
    await db
      .prepare(
        `INSERT INTO usage_daily (day, endpoint, model, calls, prompt_tokens, cached_tokens, output_tokens)
         VALUES (?1, ?2, ?3, 1, ?4, ?5, ?6)
         ON CONFLICT (day, endpoint, model) DO UPDATE SET calls = calls + 1,
           prompt_tokens = prompt_tokens + ?4, cached_tokens = cached_tokens + ?5, output_tokens = output_tokens + ?6`,
      )
      .bind(day, endpoint, model, usage.prompt, usage.cached, usage.output)
      .run();
  }
  await db
    .prepare(
      `INSERT INTO usage_devices (day, device, calls, tokens) VALUES (?1, ?2, ?3, ?4)
       ON CONFLICT (day, device) DO UPDATE SET calls = calls + ?3, tokens = tokens + ?4`,
    )
    .bind(day, device, entries.length, tokens)
    .run();
  const micros = costMicros(entries);
  if (micros <= 0) return;
  await db
    .prepare(
      `INSERT INTO usage_spend (day, device, micros) VALUES (?1, ?2, ?3)
       ON CONFLICT (day, device) DO UPDATE SET micros = micros + ?3`,
    )
    .bind(day, device, micros)
    .run();
  if (!subscription) return;
  await db
    .prepare(
      `INSERT INTO usage_subscription_spend (month, subscription, micros) VALUES (?1, ?2, ?3)
       ON CONFLICT (month, subscription) DO UPDATE SET micros = micros + ?3`,
    )
    .bind(monthOf(now), subscription, micros)
    .run();
}

/** Tokens the device has used today. */
export async function tokensToday(db: UsageDatabase, subject: string, now = new Date()): Promise<number> {
  await ensureSchema(db);
  const { results } = await db
    .prepare("SELECT tokens FROM usage_devices WHERE day = ?1 AND device = ?2")
    .bind(dayOf(now), await deviceHash(subject))
    .all<{ tokens: number }>();
  return Number(results[0]?.tokens ?? 0);
}

/** What the device has used today: tokens, and dollars spent. */
export async function deviceToday(db: UsageDatabase, subject: string, now = new Date()): Promise<{ tokens: number; spent: number }> {
  await ensureSchema(db);
  const { results } = await db
    .prepare(
      `SELECT (SELECT tokens FROM usage_devices WHERE day = ?1 AND device = ?2) AS tokens,
              (SELECT micros FROM usage_spend WHERE day = ?1 AND device = ?2) AS micros`,
    )
    .bind(dayOf(now), await deviceHash(subject))
    .all<{ tokens: number | null; micros: number | null }>();
  return { tokens: Number(results[0]?.tokens ?? 0), spent: Number(results[0]?.micros ?? 0) / 1_000_000 };
}

/** Dollars a subscription (with its family) has spent this UTC month. */
export async function subscriptionSpentThisMonth(db: UsageDatabase, subscription: string, now = new Date()): Promise<number> {
  await ensureSchema(db);
  const { results } = await db
    .prepare("SELECT micros FROM usage_subscription_spend WHERE month = ?1 AND subscription = ?2")
    .bind(monthOf(now), subscription)
    .all<{ micros: number }>();
  return Number(results[0]?.micros ?? 0) / 1_000_000;
}

export interface UsageReport {
  days: number;
  cap: number;
  totals: { calls: number; promptTokens: number; cachedTokens: number; outputTokens: number; cost: number };
  byDay: { day: string; calls: number; tokens: number; cost: number; devices: number; devicesAtCap: number }[];
  byEndpoint: {
    endpoint: string;
    model: string;
    calls: number;
    promptTokens: number;
    cachedTokens: number;
    outputTokens: number;
    tokensPerCall: number;
    cost: number;
    costPerCall: number;
  }[];
  /** The heaviest devices of the period (hashed), to spot abuse. */
  topDevices: { device: string; days: number; calls: number; tokens: number }[];
}

/** The last `days` days (UTC, today included), for the dashboard. */
export async function usageReport(db: UsageDatabase, days: number, cap: number, now = new Date()): Promise<UsageReport> {
  await ensureSchema(db);
  const since = dayOf(new Date(now.getTime() - (days - 1) * 86_400_000));
  const rows = (
    await db
      .prepare(
        `SELECT day, endpoint, model, calls, prompt_tokens, cached_tokens, output_tokens
         FROM usage_daily WHERE day >= ?1 ORDER BY day DESC, endpoint`,
      )
      .bind(since)
      .all<{ day: string; endpoint: string; model: string; calls: number; prompt_tokens: number; cached_tokens: number; output_tokens: number }>()
  ).results;
  const devices = (
    await db
      .prepare(
        `SELECT day, COUNT(*) AS devices, SUM(CASE WHEN tokens >= ?2 THEN 1 ELSE 0 END) AS at_cap
         FROM usage_devices WHERE day >= ?1 GROUP BY day`,
      )
      .bind(since, cap)
      .all<{ day: string; devices: number; at_cap: number }>()
  ).results;
  const topDevices = (
    await db
      .prepare(
        `SELECT device, COUNT(*) AS days, SUM(calls) AS calls, SUM(tokens) AS tokens
         FROM usage_devices WHERE day >= ?1 GROUP BY device ORDER BY tokens DESC LIMIT 10`,
      )
      .bind(since)
      .all<{ device: string; days: number; calls: number; tokens: number }>()
  ).results.map((r) => ({ device: r.device, days: Number(r.days), calls: Number(r.calls), tokens: Number(r.tokens) }));

  const cost = (r: (typeof rows)[number]) =>
    estimateCost(r.model, { prompt: r.prompt_tokens, cached: r.cached_tokens, output: r.output_tokens }, isBatchEndpoint(r.endpoint)) ?? 0;

  const byDayMap = new Map<string, UsageReport["byDay"][number]>();
  const byEndpointMap = new Map<string, UsageReport["byEndpoint"][number]>();
  const totals = { calls: 0, promptTokens: 0, cachedTokens: 0, outputTokens: 0, cost: 0 };
  for (const r of rows) {
    const c = cost(r);
    const day = byDayMap.get(r.day) ?? { day: r.day, calls: 0, tokens: 0, cost: 0, devices: 0, devicesAtCap: 0 };
    day.calls += r.calls;
    day.tokens += r.prompt_tokens + r.output_tokens;
    day.cost += c;
    byDayMap.set(r.day, day);
    const key = `${r.endpoint}|${r.model}`;
    const e = byEndpointMap.get(key) ?? {
      endpoint: r.endpoint, model: r.model, calls: 0, promptTokens: 0, cachedTokens: 0, outputTokens: 0, tokensPerCall: 0, cost: 0, costPerCall: 0,
    };
    e.calls += r.calls;
    e.promptTokens += r.prompt_tokens;
    e.cachedTokens += r.cached_tokens;
    e.outputTokens += r.output_tokens;
    e.cost += c;
    byEndpointMap.set(key, e);
    totals.calls += r.calls;
    totals.promptTokens += r.prompt_tokens;
    totals.cachedTokens += r.cached_tokens;
    totals.outputTokens += r.output_tokens;
    totals.cost += c;
  }
  for (const d of devices) {
    const day = byDayMap.get(d.day) ?? { day: d.day, calls: 0, tokens: 0, cost: 0, devices: 0, devicesAtCap: 0 };
    day.devices = Number(d.devices);
    day.devicesAtCap = Number(d.at_cap);
    byDayMap.set(d.day, day);
  }
  const byEndpoint = [...byEndpointMap.values()]
    .map((e) => ({
      ...e,
      tokensPerCall: Math.round((e.promptTokens + e.outputTokens) / Math.max(e.calls, 1)),
      costPerCall: e.cost / Math.max(e.calls, 1),
    }))
    .sort((a, b) => b.cost - a.cost);
  return {
    days,
    cap,
    totals,
    byDay: [...byDayMap.values()].sort((a, b) => (a.day < b.day ? 1 : -1)),
    byEndpoint,
    topDevices,
  };
}

const escapeHtml = (s: string) => s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const dollars = (n: number) => (n >= 1 ? `$${n.toFixed(2)}` : n >= 0.01 ? `$${n.toFixed(3)}` : `$${n.toFixed(5)}`);
const count = (n: number) => n.toLocaleString("en-US");

/** The dashboard as one plain page (no scripts, no outside requests). */
export function usagePage(report: UsageReport): string {
  const table = (head: string[], rows: string[][]) =>
    `<table><thead><tr>${head.map((h) => `<th>${h}</th>`).join("")}</tr></thead><tbody>${
      rows.length ? rows.map((r) => `<tr>${r.map((c) => `<td>${c}</td>`).join("")}</tr>`).join("") : `<tr><td colspan="${head.length}">Nothing yet</td></tr>`
    }</tbody></table>`;
  const t = report.totals;
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>PageChime costs</title>
<style>
:root{color-scheme:light dark;--bg:#fbfaf7;--fg:#1d1d1b;--muted:#6b6b66;--line:#e2e0da}
@media (prefers-color-scheme:dark){:root{--bg:#141413;--fg:#f0eee8;--muted:#a3a19a;--line:#33322f}}
body{margin:0;padding:24px 16px;background:var(--bg);color:var(--fg);font:15px/1.45 -apple-system,system-ui,sans-serif}
main{max-width:1000px;margin:0 auto}h1{font-size:24px;margin:0 0 4px}h2{font-size:17px;margin:28px 0 8px}
p{color:var(--muted);margin:0 0 12px}.tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:12px;margin:16px 0}
.tile{border:1px solid var(--line);border-radius:10px;padding:12px}.tile b{display:block;font-size:22px}
.scroll{overflow-x:auto}table{border-collapse:collapse;width:100%;font-variant-numeric:tabular-nums}
th,td{text-align:right;padding:6px 8px;border-bottom:1px solid var(--line);white-space:nowrap}th:first-child,td:first-child{text-align:left}
th{color:var(--muted);font-weight:600}
</style></head><body><main>
<h1>PageChime AI costs</h1>
<p>Last ${report.days} days (UTC). Estimated from token counts at list prices (half price for "-batch" endpoints, which use the Batch API); the OpenAI bill is the real number. Daily cap per device: ${count(report.cap)} tokens.</p>
<div class="tiles">
<div class="tile"><b>${dollars(t.cost)}</b>estimated cost</div>
<div class="tile"><b>${count(t.calls)}</b>AI calls</div>
<div class="tile"><b>${count(t.promptTokens + t.outputTokens)}</b>tokens</div>
<div class="tile"><b>${t.promptTokens ? Math.round((t.cachedTokens / t.promptTokens) * 100) : 0}%</b>of input from OpenAI's cache</div>
</div>
<h2>By endpoint</h2><div class="scroll">${table(
    ["Endpoint", "Model", "Calls", "Input", "Cached", "Output", "Tokens / call", "Cost", "Cost / call"],
    report.byEndpoint.map((e) => [
      escapeHtml(e.endpoint), escapeHtml(e.model), count(e.calls), count(e.promptTokens), count(e.cachedTokens),
      count(e.outputTokens), count(e.tokensPerCall), dollars(e.cost), dollars(e.costPerCall),
    ]),
  )}</div>
<h2>By day</h2><div class="scroll">${table(
    ["Day", "Calls", "Tokens", "Cost", "Devices", "At the cap"],
    report.byDay.map((d) => [d.day, count(d.calls), count(d.tokens), dollars(d.cost), count(d.devices), count(d.devicesAtCap)]),
  )}</div>
<h2>Heaviest devices</h2><p>Hashed; no way to tell who they are.</p><div class="scroll">${table(
    ["Device", "Days", "Calls", "Tokens"],
    report.topDevices.map((d) => [escapeHtml(d.device), count(d.days), count(d.calls), count(d.tokens)]),
  )}</div>
</main></body></html>`;
}
