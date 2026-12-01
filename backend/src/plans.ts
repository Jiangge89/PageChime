/**
 * Free tier and subscription (docs/book-centered-design.md, section 10).
 *
 * Reading is never limited. What's limited for free users is what costs
 * money: whole-book analysis with pictures (a few books a month; beyond
 * that books are still added, analyzed from their words only) and live
 * analysis while reading without photographing anything (the first few
 * readings a day; after that keywords only). Subscribers skip both limits
 * but keep the daily anti-abuse token cap (src/usage.ts).
 *
 * Everything is kept by "owner": today `device:<hash>` (the App Attest key,
 * hashed as in usage.ts). Once a session carries an account (stage E),
 * `ownerOf` can return `account:<id>` and the same tables work unchanged.
 *
 * The numbers are PROVISIONAL (section 15, item 1): the doc's suggestions
 * as defaults, each overridable by a wrangler.toml var, so they change
 * without an app update. The app shows whatever POST /v1/plan says.
 */
import { DeviceCheckError, type DeviceCheck, type DeviceCheckEnvironment } from "./deviceCheck";
import type { VerifiedTransaction } from "./appStore";
import type { Session } from "./tokens";
import { deviceHash, type UsageDatabase } from "./usage";

/** PROVISIONAL numbers, from section 10.2 and 10.4 of the design doc. */
export const DEFAULT_FREE_TIER = {
  /** New books analyzed with their pictures, per calendar month (UTC). */
  bookScansPerMonth: 3,
  /** Readings without photographing a book that get live AI analysis, per UTC day. */
  liveReadingsPerDay: 2,
  /**
   * Readings of a photographed book or its cover, per UTC day: not limited
   * in practice, but a phone that claims every reading is one can't get
   * live analysis all day for free.
   */
  bookReadingsPerDay: 20,
  /** Pictures one free book scan may have analyzed (its pages and retakes). */
  picturesPerScan: 100,
  /** Sounds guessed from a cover, and whole-book overviews, per UTC day. */
  coverGuessesPerDay: 10,
  overviewsPerDay: 10,
  /**
   * Post-reading improvements that aren't shared (sharing off, or a book
   * without a barcode), whatever asked for them (src/improve.ts): per book
   * and in all, per calendar month (UTC). Shared ones aren't limited.
   */
  privateImprovementsPerBook: 2,
  privateImprovementsPerMonth: 5,
  /** Devices that may use one subscription at a time (seen in the last 30 days). */
  devicesPerSubscription: 10,
};

export type FreeTier = typeof DEFAULT_FREE_TIER;

export const DEFAULT_PRODUCT_IDS = ["com.cliffdao.pagechime.plus.monthly", "com.cliffdao.pagechime.plus.yearly"];

export interface PlanEnv {
  FREE_BOOK_SCANS_PER_MONTH?: string;
  FREE_LIVE_READINGS_PER_DAY?: string;
  FREE_BOOK_READINGS_PER_DAY?: string;
  FREE_PICTURES_PER_SCAN?: string;
  FREE_COVER_GUESSES_PER_DAY?: string;
  FREE_OVERVIEWS_PER_DAY?: string;
  FREE_PRIVATE_IMPROVEMENTS_PER_BOOK?: string;
  FREE_PRIVATE_IMPROVEMENTS_PER_MONTH?: string;
  SUBSCRIPTION_DEVICES?: string;
  /** Comma-separated App Store product ids that count as a subscription. */
  SUBSCRIPTION_PRODUCT_IDS?: string;
  /** "false" turns the free limits off (everyone gets everything). */
  FREE_LIMITS?: string;
}

function count(value: string | undefined, fallback: number): number {
  const n = Number(value);
  return value !== undefined && value !== "" && Number.isInteger(n) && n >= 0 ? n : fallback;
}

export function freeTier(env: PlanEnv): FreeTier {
  return {
    bookScansPerMonth: count(env.FREE_BOOK_SCANS_PER_MONTH, DEFAULT_FREE_TIER.bookScansPerMonth),
    liveReadingsPerDay: count(env.FREE_LIVE_READINGS_PER_DAY, DEFAULT_FREE_TIER.liveReadingsPerDay),
    bookReadingsPerDay: count(env.FREE_BOOK_READINGS_PER_DAY, DEFAULT_FREE_TIER.bookReadingsPerDay),
    picturesPerScan: count(env.FREE_PICTURES_PER_SCAN, DEFAULT_FREE_TIER.picturesPerScan),
    coverGuessesPerDay: count(env.FREE_COVER_GUESSES_PER_DAY, DEFAULT_FREE_TIER.coverGuessesPerDay),
    overviewsPerDay: count(env.FREE_OVERVIEWS_PER_DAY, DEFAULT_FREE_TIER.overviewsPerDay),
    privateImprovementsPerBook: count(env.FREE_PRIVATE_IMPROVEMENTS_PER_BOOK, DEFAULT_FREE_TIER.privateImprovementsPerBook),
    privateImprovementsPerMonth: count(env.FREE_PRIVATE_IMPROVEMENTS_PER_MONTH, DEFAULT_FREE_TIER.privateImprovementsPerMonth),
    devicesPerSubscription: count(env.SUBSCRIPTION_DEVICES, DEFAULT_FREE_TIER.devicesPerSubscription),
  };
}

export function productIds(env: PlanEnv): string[] {
  const ids = (env.SUBSCRIPTION_PRODUCT_IDS ?? "").split(",").map((s) => s.trim()).filter(Boolean);
  return ids.length ? ids : DEFAULT_PRODUCT_IDS;
}

export function limitsEnforced(env: PlanEnv): boolean {
  return env.FREE_LIMITS !== "false";
}

/** Who quotas and subscriptions belong to. See the file comment. */
export async function ownerOf(session: Session): Promise<string> {
  return `device:${await deviceHash(session.sub)}`;
}

export const monthOf = (now: Date) => now.toISOString().slice(0, 7);
const dayOf = (now: Date) => now.toISOString().slice(0, 10);

/** Midnight UTC on the first of next month. */
export function nextMonth(now: Date): string {
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1)).toISOString();
}

const SCHEMA = [
  `CREATE TABLE IF NOT EXISTS free_book_scans (
    month TEXT NOT NULL,
    owner TEXT NOT NULL,
    scan TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (month, owner, scan)
  )`,
  // Other free uses counted per day: readings of a book, cover guesses, overviews.
  `CREATE TABLE IF NOT EXISTS free_daily_uses (
    day TEXT NOT NULL,
    owner TEXT NOT NULL,
    kind TEXT NOT NULL,
    item TEXT NOT NULL,
    PRIMARY KEY (day, owner, kind, item)
  )`,
  `CREATE TABLE IF NOT EXISTS free_scan_pictures (
    month TEXT NOT NULL,
    owner TEXT NOT NULL,
    scan TEXT NOT NULL,
    pictures INTEGER NOT NULL,
    PRIMARY KEY (month, owner, scan)
  )`,
  // How this month's DeviceCheck went: "ok", "rejected" (Apple refused the
  // token) or "error" (Apple didn't answer). No row: no token was sent.
  `CREATE TABLE IF NOT EXISTS free_device_checks (
    month TEXT NOT NULL,
    owner TEXT NOT NULL,
    outcome TEXT NOT NULL,
    PRIMARY KEY (month, owner)
  )`,
  `CREATE TABLE IF NOT EXISTS free_live_readings (
    day TEXT NOT NULL,
    owner TEXT NOT NULL,
    reading TEXT NOT NULL,
    PRIMARY KEY (day, owner, reading)
  )`,
  // DeviceCheck per owner and month: whether the bits were read, whether
  // they said a previous install used the month up, whether we set them.
  `CREATE TABLE IF NOT EXISTS free_months (
    month TEXT NOT NULL,
    owner TEXT NOT NULL,
    checked INTEGER NOT NULL DEFAULT 0,
    used_up_before INTEGER NOT NULL DEFAULT 0,
    marked INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (month, owner)
  )`,
  `CREATE TABLE IF NOT EXISTS subscriptions (
    original_transaction_id TEXT PRIMARY KEY,
    product_id TEXT NOT NULL,
    environment TEXT NOT NULL,
    expires_at INTEGER NOT NULL,
    revoked INTEGER NOT NULL DEFAULT 0,
    trial INTEGER NOT NULL DEFAULT 0,
    app_account_token TEXT,
    signed_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
  )`,
  `CREATE TABLE IF NOT EXISTS subscription_owners (
    owner TEXT PRIMARY KEY,
    original_transaction_id TEXT NOT NULL,
    seen_at INTEGER NOT NULL
  )`,
  // The Sign in with Apple account a subscribed device is signed in to:
  // everyone in that account's family gets Plus (design doc 10.2).
  `CREATE TABLE IF NOT EXISTS subscription_accounts (
    account_id TEXT PRIMARY KEY,
    original_transaction_id TEXT NOT NULL,
    seen_at INTEGER NOT NULL
  )`,
];

const schemaReady = new WeakMap<UsageDatabase, Promise<void>>();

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

export interface Subscription {
  /** The App Store original transaction id. Not sent to the app: a family member shouldn't see the subscriber's. */
  id: string;
  productId: string;
  environment: string;
  expiresAt: number;
  trial: boolean;
}

function subscriptionFrom(row: { id: string; product_id: string; environment: string; expires_at: number; trial: number } | undefined): Subscription | null {
  return row ? { id: row.id, productId: row.product_id, environment: row.environment, expiresAt: Number(row.expires_at), trial: Number(row.trial) === 1 } : null;
}

/** The owner's subscription, if active now. */
export async function activeSubscription(db: UsageDatabase, owner: string, now = new Date()): Promise<Subscription | null> {
  await ensureSchema(db);
  const { results } = await db
    .prepare(
      `SELECT s.original_transaction_id AS id, s.product_id, s.environment, s.expires_at, s.trial FROM subscription_owners o
       JOIN subscriptions s ON s.original_transaction_id = o.original_transaction_id
       WHERE o.owner = ?1 AND s.revoked = 0 AND s.expires_at > ?2 AND o.seen_at > ?3`,
    )
    .bind(owner, now.getTime(), now.getTime() - DEVICE_LINK_DAYS * 86_400_000)
    .all<{ id: string; product_id: string; environment: string; expires_at: number; trial: number }>();
  return subscriptionFrom(results[0]);
}

export type LinkResult = { ok: true } | { ok: false; reason: "too_many_devices" };

/**
 * Stores a verified transaction and links the owner to it. The newest
 * signed copy wins (renewals, refunds). One purchase can be used on a few
 * devices (the family's phones, Family Sharing) but not handed around.
 */
export async function saveSubscription(
  db: UsageDatabase,
  owner: string,
  transaction: VerifiedTransaction,
  devicesAllowed: number,
  now = new Date(),
): Promise<LinkResult> {
  await updateSubscription(db, transaction, now);
  const id = transaction.originalTransactionId;
  const recent = now.getTime() - DEVICE_LINK_DAYS * 86_400_000;
  const { results } = await db
    .prepare(
      `SELECT COUNT(*) AS devices FROM subscription_owners
       WHERE original_transaction_id = ?1 AND seen_at > ?2 AND owner != ?3`,
    )
    .bind(id, recent, owner)
    .all<{ devices: number }>();
  if (Number(results[0]?.devices ?? 0) >= devicesAllowed) return { ok: false, reason: "too_many_devices" };
  await db
    .prepare(
      `INSERT INTO subscription_owners (owner, original_transaction_id, seen_at) VALUES (?1, ?2, ?3)
       ON CONFLICT (owner) DO UPDATE SET original_transaction_id = ?2, seen_at = ?3`,
    )
    .bind(owner, id, now.getTime())
    .run();
  return { ok: true };
}

/**
 * Stores a verified transaction without linking anyone to it: from a
 * phone, or from the App Store's own notification (a renewal, a refund).
 * The newest signed copy wins.
 */
export async function updateSubscription(db: UsageDatabase, transaction: VerifiedTransaction, now = new Date()): Promise<void> {
  await ensureSchema(db);
  const id = transaction.originalTransactionId;
  await db
    .prepare(
      `INSERT INTO subscriptions (original_transaction_id, product_id, environment, expires_at, revoked, trial, app_account_token, signed_at, updated_at)
       VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)
       ON CONFLICT (original_transaction_id) DO UPDATE SET
         product_id = ?2, environment = ?3, expires_at = ?4, revoked = ?5, trial = ?6,
         app_account_token = COALESCE(?7, app_account_token), signed_at = ?8, updated_at = ?9
       WHERE ?8 >= subscriptions.signed_at`,
    )
    .bind(
      id,
      transaction.productId,
      transaction.environment,
      transaction.expiresDate ?? 0,
      transaction.revocationDate ? 1 : 0,
      transaction.offerType === 1 ? 1 : 0,
      transaction.appAccountToken,
      transaction.signedDate,
      now.getTime(),
    )
    .run();
}

/**
 * A device counts toward a subscription, and has it, while it's been seen
 * with it in the last 30 days: the app sends its transaction at every
 * launch, so a phone in use never notices, and a leaked transaction can't
 * keep adding phones that stay subscribed.
 */
export const DEVICE_LINK_DAYS = 30;
/**
 * An account a subscribed phone was signed in to keeps bringing Plus to its
 * family for 90 days after that phone last opened the app, so the family
 * doesn't lose it when the subscriber reads less.
 */
export const ACCOUNT_LINK_DAYS = 90;

/** Accounts one subscription can cover: a family's worth of Apple IDs. */
export const ACCOUNTS_PER_SUBSCRIPTION = 6;

/**
 * Remembers that the account this device is signed in to has the device's
 * subscription, so the account's family gets Plus too. A purchase covers a
 * few accounts at most, like devicesPerSubscription.
 */
export async function linkAccountSubscription(db: UsageDatabase, owner: string, accountId: string, now = new Date()): Promise<void> {
  await ensureSchema(db);
  const { results } = await db
    .prepare("SELECT original_transaction_id AS id FROM subscription_owners WHERE owner = ?1")
    .bind(owner)
    .all<{ id: string }>();
  const id = results[0]?.id;
  if (!id) return;
  const recent = now.getTime() - ACCOUNT_LINK_DAYS * 86_400_000;
  const { results: counted } = await db
    .prepare("SELECT COUNT(*) AS n FROM subscription_accounts WHERE original_transaction_id = ?1 AND seen_at > ?2 AND account_id != ?3")
    .bind(id, recent, accountId)
    .all<{ n: number }>();
  if (Number(counted[0]?.n ?? 0) >= ACCOUNTS_PER_SUBSCRIPTION) return;
  await db
    .prepare(
      `INSERT INTO subscription_accounts (account_id, original_transaction_id, seen_at) VALUES (?1, ?2, ?3)
       ON CONFLICT (account_id) DO UPDATE SET original_transaction_id = ?2, seen_at = ?3`,
    )
    .bind(accountId, id, now.getTime())
    .run();
}

/** An active subscription of any of these accounts (the newest to expire), if there is one. */
export async function activeSubscriptionOfAccounts(db: UsageDatabase, accounts: string[], now = new Date()): Promise<Subscription | null> {
  if (accounts.length === 0) return null;
  await ensureSchema(db);
  const marks = accounts.map((_, i) => `?${i + 2}`).join(", ");
  const { results } = await db
    .prepare(
      `SELECT s.original_transaction_id AS id, s.product_id, s.environment, s.expires_at, s.trial FROM subscription_accounts a
       JOIN subscriptions s ON s.original_transaction_id = a.original_transaction_id
       WHERE a.account_id IN (${marks}) AND s.revoked = 0 AND s.expires_at > ?1 AND a.seen_at > ?${accounts.length + 2}
       ORDER BY s.expires_at DESC LIMIT 1`,
    )
    .bind(now.getTime(), ...accounts, now.getTime() - ACCOUNT_LINK_DAYS * 86_400_000)
    .all<{ id: string; product_id: string; environment: string; expires_at: number; trial: number }>();
  return subscriptionFrom(results[0]);
}

/** A deleted account no longer brings its subscription to a family. */
export async function forgetAccountSubscription(db: UsageDatabase, accountId: string): Promise<void> {
  await ensureSchema(db);
  await db.prepare("DELETE FROM subscription_accounts WHERE account_id = ?1").bind(accountId).run();
}

interface MonthState {
  checked: boolean;
  usedUpBefore: boolean;
  marked: boolean;
}

async function monthState(db: UsageDatabase, owner: string, month: string): Promise<MonthState> {
  const { results } = await db
    .prepare("SELECT checked, used_up_before, marked FROM free_months WHERE month = ?1 AND owner = ?2")
    .bind(month, owner)
    .all<{ checked: number; used_up_before: number; marked: number }>();
  const row = results[0];
  return { checked: Number(row?.checked ?? 0) === 1, usedUpBefore: Number(row?.used_up_before ?? 0) === 1, marked: Number(row?.marked ?? 0) === 1 };
}

async function setMonthState(db: UsageDatabase, owner: string, month: string, state: MonthState) {
  await db
    .prepare(
      `INSERT INTO free_months (month, owner, checked, used_up_before, marked) VALUES (?1, ?2, ?3, ?4, ?5)
       ON CONFLICT (month, owner) DO UPDATE SET checked = ?3, used_up_before = ?4, marked = ?5`,
    )
    .bind(month, owner, state.checked ? 1 : 0, state.usedUpBefore ? 1 : 0, state.marked ? 1 : 0)
    .run();
}

async function scansThisMonth(db: UsageDatabase, owner: string, month: string): Promise<number> {
  const { results } = await db
    .prepare("SELECT COUNT(*) AS n FROM free_book_scans WHERE month = ?1 AND owner = ?2")
    .bind(month, owner)
    .all<{ n: number }>();
  return Number(results[0]?.n ?? 0);
}

async function readingsToday(db: UsageDatabase, owner: string, day: string): Promise<number> {
  const { results } = await db
    .prepare("SELECT COUNT(*) AS n FROM free_live_readings WHERE day = ?1 AND owner = ?2")
    .bind(day, owner)
    .all<{ n: number }>();
  return Number(results[0]?.n ?? 0);
}

/**
 * A free whole-book scan's pictures may be analyzed: true if this scan
 * (the app sends the book's id) already counts this month, or one more
 * fits. Every page, retake and re-analysis of that book is then free.
 */
export async function allowBookScan(db: UsageDatabase, owner: string, scan: string, limit: number, now = new Date()): Promise<boolean> {
  await ensureSchema(db);
  const month = monthOf(now);
  const exists = async () =>
    (
      await db
        .prepare("SELECT 1 AS hit FROM free_book_scans WHERE month = ?1 AND owner = ?2 AND scan = ?3")
        .bind(month, owner, scan)
        .all<{ hit: number }>()
    ).results.length > 0;
  if (await exists()) return true;
  // A previous install used this month up (DeviceCheck): nothing more.
  const effective = (await monthState(db, owner, month)).usedUpBefore ? 0 : limit;
  // One statement, so two pages arriving together can't both take the last scan.
  await db
    .prepare(
      `INSERT OR IGNORE INTO free_book_scans (month, owner, scan, created_at)
       SELECT ?1, ?2, ?3, ?4 WHERE (SELECT COUNT(*) FROM free_book_scans WHERE month = ?1 AND owner = ?2) < ?5`,
    )
    .bind(month, owner, scan, now.getTime(), effective)
    .run();
  return exists();
}

/** One more free use of `kind` today (`item` again is free), up to `limit` a day. */
export async function allowDailyUse(db: UsageDatabase, owner: string, kind: string, item: string, limit: number, now = new Date()): Promise<boolean> {
  await ensureSchema(db);
  const day = dayOf(now);
  await db
    .prepare(
      `INSERT OR IGNORE INTO free_daily_uses (day, owner, kind, item)
       SELECT ?1, ?2, ?3, ?4 WHERE (SELECT COUNT(*) FROM free_daily_uses WHERE day = ?1 AND owner = ?2 AND kind = ?3) < ?5`,
    )
    .bind(day, owner, kind, item, limit)
    .run();
  const { results } = await db
    .prepare("SELECT 1 AS hit FROM free_daily_uses WHERE day = ?1 AND owner = ?2 AND kind = ?3 AND item = ?4")
    .bind(day, owner, kind, item)
    .all<{ hit: number }>();
  return results.length > 0;
}

/** Counts one more picture of a free scan; false once it has had `limit`. */
export async function countScanPicture(db: UsageDatabase, owner: string, scan: string, limit: number, now = new Date()): Promise<boolean> {
  await ensureSchema(db);
  const month = monthOf(now);
  await db
    .prepare(
      `INSERT INTO free_scan_pictures (month, owner, scan, pictures) VALUES (?1, ?2, ?3, 1)
       ON CONFLICT (month, owner, scan) DO UPDATE SET pictures = pictures + 1`,
    )
    .bind(month, owner, scan)
    .run();
  const { results } = await db
    .prepare("SELECT pictures FROM free_scan_pictures WHERE month = ?1 AND owner = ?2 AND scan = ?3")
    .bind(month, owner, scan)
    .all<{ pictures: number }>();
  return Number(results[0]?.pictures ?? 0) <= limit;
}

/**
 * Whether DeviceCheck lets this device have free picture scans this month:
 * it sent a token Apple accepted, or Apple couldn't be reached (fail open).
 * A device that never sent one, or sent one Apple refused, could be a
 * reinstall hiding that it used the month up.
 */
export async function deviceCheckAllowsFreeScans(db: UsageDatabase, owner: string, now = new Date()): Promise<boolean> {
  await ensureSchema(db);
  const { results } = await db
    .prepare("SELECT outcome FROM free_device_checks WHERE month = ?1 AND owner = ?2")
    .bind(monthOf(now), owner)
    .all<{ outcome: string }>();
  const outcome = results[0]?.outcome;
  return outcome === "ok" || outcome === "error";
}

async function recordDeviceCheck(db: UsageDatabase, owner: string, month: string, outcome: "ok" | "rejected" | "error") {
  await db
    .prepare(
      `INSERT INTO free_device_checks (month, owner, outcome) VALUES (?1, ?2, ?3)
       ON CONFLICT (month, owner) DO UPDATE SET outcome = ?3`,
    )
    .bind(month, owner, outcome)
    .run();
}

/** A reading without a book may use live analysis: the same reading again, or one more today. */
export async function allowLiveReading(db: UsageDatabase, owner: string, reading: string, limit: number, now = new Date()): Promise<boolean> {
  await ensureSchema(db);
  const day = dayOf(now);
  await db
    .prepare(
      `INSERT OR IGNORE INTO free_live_readings (day, owner, reading)
       SELECT ?1, ?2, ?3 WHERE (SELECT COUNT(*) FROM free_live_readings WHERE day = ?1 AND owner = ?2) < ?4`,
    )
    .bind(day, owner, reading, limit)
    .run();
  const { results } = await db
    .prepare("SELECT 1 AS hit FROM free_live_readings WHERE day = ?1 AND owner = ?2 AND reading = ?3")
    .bind(day, owner, reading)
    .all<{ hit: number }>();
  return results.length > 0;
}

export interface Plan {
  subscribed: boolean;
  subscription: Omit<Subscription, "id"> | null;
  /** "family": someone else in this account's family subscribes. */
  through: "own" | "family" | null;
  /** Product ids the app offers. */
  products: string[];
  free: {
    /** The numbers aren't final yet (design doc, section 15). */
    provisional: true;
    enforced: boolean;
    bookScans: { limit: number; used: number; remaining: number; resetsAt: string };
    liveReadings: { limit: number; used: number; remaining: number };
    privateImprovements: { perBook: number; perMonth: number };
  };
  /** Whether a reinstall keeps "used up": "on", "off" (no key configured) or "unavailable" (no token, or Apple failed). */
  deviceCheck: "on" | "off" | "unavailable";
}

export interface DeviceCheckInput {
  client: DeviceCheck | null;
  token?: string;
  environment: DeviceCheckEnvironment;
}

/**
 * Applies DeviceCheck for the month: a new install learns that an earlier
 * one used the month up, and once this one has, Apple is told.
 */
async function syncDeviceCheck(
  db: UsageDatabase,
  owner: string,
  input: DeviceCheckInput,
  limit: number,
  now: Date,
): Promise<Plan["deviceCheck"]> {
  if (!input.client) return "off";
  if (!input.token) return "unavailable";
  const month = monthOf(now);
  const state = await monthState(db, owner, month);
  try {
    let bit1 = false;
    if (!state.checked) {
      const bits = await input.client.query(input.token, input.environment);
      bit1 = bits.bit1;
      state.checked = true;
      state.usedUpBefore = bits.bit0 && bits.lastUpdate === month;
      // Already set this month by an earlier install: nothing to write.
      if (state.usedUpBefore) state.marked = true;
    }
    if (!state.marked && limit > 0 && (await scansThisMonth(db, owner, month)) >= limit) {
      await input.client.update(input.token, input.environment, { bit0: true, bit1 });
      state.marked = true;
    }
    await setMonthState(db, owner, month, state);
    await recordDeviceCheck(db, owner, month, "ok");
    return "on";
  } catch (e) {
    console.warn("DeviceCheck failed", e instanceof Error ? e.message : e);
    const status = e instanceof DeviceCheckError ? e.status : undefined;
    await recordDeviceCheck(db, owner, month, status !== undefined && status >= 400 && status < 500 ? "rejected" : "error").catch(() => undefined);
    return "unavailable";
  }
}

export async function currentPlan(
  db: UsageDatabase,
  owner: string,
  env: PlanEnv,
  deviceCheck: DeviceCheckInput,
  now = new Date(),
  family: Subscription | null = null,
): Promise<Plan> {
  await ensureSchema(db);
  const tier = freeTier(env);
  const own = await activeSubscription(db, owner, now);
  const subscription = own ?? family;
  const check = subscription ? (deviceCheck.client ? "on" : "off") : await syncDeviceCheck(db, owner, deviceCheck, tier.bookScansPerMonth, now);
  const month = monthOf(now);
  const used = await scansThisMonth(db, owner, month);
  const usedUpBefore = (await monthState(db, owner, month)).usedUpBefore;
  const readings = await readingsToday(db, owner, dayOf(now));
  const enforced = limitsEnforced(env);
  return {
    subscribed: subscription !== null,
    subscription: subscription && { productId: subscription.productId, environment: subscription.environment, expiresAt: subscription.expiresAt, trial: subscription.trial },
    through: own ? "own" : family ? "family" : null,
    products: productIds(env),
    free: {
      provisional: true,
      enforced,
      bookScans: {
        limit: tier.bookScansPerMonth,
        used,
        remaining: !enforced ? tier.bookScansPerMonth : usedUpBefore ? 0 : Math.max(0, tier.bookScansPerMonth - used),
        resetsAt: nextMonth(now),
      },
      liveReadings: {
        limit: tier.liveReadingsPerDay,
        used: readings,
        remaining: !enforced ? tier.liveReadingsPerDay : Math.max(0, tier.liveReadingsPerDay - readings),
      },
      privateImprovements: { perBook: tier.privateImprovementsPerBook, perMonth: tier.privateImprovementsPerMonth },
    },
    deviceCheck: check,
  };
}
