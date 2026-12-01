/**
 * PageChime API — keeps the OpenAI key off the device.
 *
 * Flow:
 *   1. POST /v1/challenge            → one-time challenge
 *   2. POST /v1/attest  (new key)    → App Attest attestation  → session token
 *      POST /v1/assert  (known key)  → App Attest assertion    → session token
 *   3. POST /v1/analyze (Bearer)     → sound analysis for new story text
 *      POST /v1/analyze-page (Bearer) → sound cues for a photographed page (text, picture)
 *      POST /v1/book/overview (Bearer) → who and what a whole book is about, in sounds
 *      POST /v1/book/predict (Bearer) → sounds a book will probably need, from its cover only
 *      GET  /v1/books/<isbn>?language= (Bearer) → a book's shared sound plan (hashes, no text)
 *           with its version, credits and this family's part; &since=<version> adds
 *           the edits other families' improvements made since then (src/sharing.ts)
 *      POST /v1/books/<isbn>/pages (Bearer) → analyze a page and add it to the shared plan
 *      GET  /v1/library (Bearer)     → cloud sound library manifest
 *      GET  /v1/sounds/<file> (Bearer) → audio file from the library
 *      POST /v1/improve/check (Bearer)  → should this book be improved now? (counts only; src/improve.ts)
 *      POST /v1/improve/upload (Bearer) → readings and the book, kept for the chosen retention
 *      GET  /v1/improve/books/<id> (Bearer) → the book's improved plan and its version
 *      DELETE /v1/improve/books/<id> (Bearer) → forget the book
 *      POST /v1/improve/retention, /v1/improve/forget (Bearer) → change retention, delete uploads
 *      POST /v1/improve/share (Bearer) → the sharing switch; off withdraws votes not yet accepted
 *
 * The cron trigger (scheduled) deletes expired readings and runs the
 * improvement batches (src/improve.ts).
 *   4. Optional: Sign in with Apple, the cloud bookshelf and deleting the
 *      account (src/accountRoutes.ts): /v1/auth/*, /v1/account, /v1/shelves/*.
 *      Session tokens of a signed-in device carry its account.
 *
 * Every AI call's token counts go to D1 (src/usage.ts), and a device that
 * has used DAILY_TOKEN_CAP tokens today gets 429 {code: "daily_limit"}.
 *   GET /admin/usage       (browser password = ADMIN_TOKEN) → cost dashboard
 *   GET /v1/admin/usage    (Bearer ADMIN_TOKEN)            → the same as JSON
 *
 * Free tier and subscription (src/plans.ts, design doc section 10):
 *   POST /v1/plan (Bearer) {deviceToken?} → subscription and this month's free allowance
 *   POST /v1/subscription (Bearer) {transaction} → verify an App Store transaction, then the plan
 * Free users: pictures of new books are analyzed for a few books a month
 * (the app sends `scan`, the book's id; beyond that pages are analyzed from
 * their words and the answer says `pictureSkipped`), and live analysis while
 * reading without a book (`reading: {id, mode: "noBook"}`) for a few
 * readings a day (then 429 {code: "free_limit"}). Subscribers skip both.
 *
 * In local development (ALLOW_DEV_SESSIONS=true), POST /v1/dev-session
 * returns a token without App Attest, since the simulator can't attest.
 */
import { AttestationError, verifyAssertion, verifyAttestation, type AttestedKey } from "./appAttest";
import { accountForDevice, handleAccountRequest } from "./accountRoutes";
import { handleFamilyRequest } from "./familyRoutes";
import type { AccountDatabase } from "./accounts";
import { analyzeWithOpenAI, parseAnalyzeRequest, SoundCatalog, UpstreamError } from "./analyze";
import { APPLE_APP_ATTEST_ROOT_PEM, APPLE_ROOT_CA_G3_PEM } from "./appleRoot";
import { TransactionError, verifyNotification, verifyTransaction } from "./appStore";
import { plusFor, type Plus } from "./entitlement";
import { deviceCheckClient, type DeviceCheck, type DeviceCheckEnvironment } from "./deviceCheck";
import {
  allowBookScan,
  allowDailyUse,
  allowLiveReading,
  countScanPicture,
  deviceCheckAllowsFreeScans,
  currentPlan,
  freeTier,
  limitsEnforced,
  nextMonth,
  ownerOf,
  productIds,
  saveSubscription,
  updateSubscription,
  type PlanEnv,
} from "./plans";
import { fromBase64, pemToDer, sha256, textEncoder, toBase64Url } from "./encoding";
import { recordGaps, type GapDatabase, type SoundGap } from "./gaps";
import { overviewWithOpenAI, parseCoverRequest, parseOverviewRequest, predictFromCoverWithOpenAI } from "./book";
import { analyzePageWithOpenAI, parsePageRequest, type PageRequest } from "./page";
import {
  changeRetention,
  checkBook,
  deleteBook,
  forgetUploads,
  improveConfig,
  improveReport,
  loadPlan,
  MAX_UPLOAD_BYTES,
  ownerOf as improveOwnerOf,
  parseCheck,
  parseRetention,
  parseUpload,
  runImprovements,
  setSharing,
  storeUpload,
  type ImproveDatabase,
  type ImproveEnv,
  type PrivateLimits,
} from "./improve";
import { isValidISBN, loadSharedBook, planLanguage, saveOverview, savePage, type BookDatabase, type BookLanguage } from "./shared";
import { contributorOf, sharedUpdates, sharingConfig } from "./sharing";
import { FILE_PATTERN, loadManifest, mergedCatalog, SOUND_PREFIX, type ObjectStore } from "./library";
import { createChallenge, createSessionToken, verifyChallenge, verifySessionToken, type Session } from "./tokens";
import {
  DEFAULT_DAILY_TOKEN_CAP,
  DEFAULT_DEVICE_DAILY_BUDGET,
  DEFAULT_SUBSCRIPTION_MONTHLY_BUDGET,
  deviceHash,
  deviceToday,
  recordUsage,
  subscriptionSpentThisMonth,
  usagePage,
  usageReport,
  type UsageDatabase,
  type UsageEntry,
} from "./usage";

/** Subset of the Workers rate limiting binding we use. */
export interface RateLimiter {
  limit(options: { key: string }): Promise<{ success: boolean }>;
}

/** Subset of a KV namespace we use. */
export interface KeyStore {
  get(key: string): Promise<string | null>;
  put(key: string, value: string, options?: { expirationTtl?: number }): Promise<void>;
}

/**
 * A challenge is good for one sign-in, attestation or assertion: a second
 * use (a replayed request) is refused. Kept until it would have expired.
 */
export async function useChallenge(env: Pick<Env, "TOKEN_SECRET" | "DEVICE_KEYS">, challenge: string): Promise<boolean> {
  if (!(await verifyChallenge(env.TOKEN_SECRET, challenge))) return false;
  const key = `challenge-used:${challenge.split(".")[2]}`;
  if (await env.DEVICE_KEYS.get(key)) return false;
  await env.DEVICE_KEYS.put(key, "1", { expirationTtl: 600 });
  return true;
}

export interface Env extends ImproveEnv, PlanEnv {
  OPENAI_API_KEY: string;
  TOKEN_SECRET: string;
  /** "<Team ID>.<bundle ID>" — App Attest keys are bound to it. */
  APP_ID: string;
  OPENAI_MODEL?: string;
  /** Model for whole-book work (overview, pages with pictures); defaults to OPENAI_MODEL. */
  OPENAI_BOOK_MODEL?: string;
  ALLOW_DEV_SESSIONS?: string;
  DEVICE_KEYS: KeyStore;
  /** Per-device limit on analysis requests. */
  DEVICE_LIMITER: RateLimiter;
  /** Per-IP limit on challenge, attest, assert and dev-session requests. */
  AUTH_LIMITER: RateLimiter;
  /** Per-device limit on library and sound file requests. */
  SOUNDS_LIMITER: RateLimiter;
  /** R2 bucket with library.json and sounds/. Optional: without it the library is empty. */
  SOUNDS?: ObjectStore;
  /** D1 database counting sounds stories asked for that the library lacks. Optional. */
  GAPS?: GapDatabase;
  /** D1 database of shared book plans by ISBN. Optional: without it nothing is shared. */
  BOOKS?: BookDatabase;
  /** D1 database of token counts (cost dashboard, daily cap). Optional: without it nothing is logged or capped. */
  USAGE?: UsageDatabase;
  /** Tokens a device may use per UTC day; defaults to DEFAULT_DAILY_TOKEN_CAP. */
  DAILY_TOKEN_CAP?: string;
  /** Dollars a device may spend on AI per UTC day; defaults to DEFAULT_DEVICE_DAILY_BUDGET. */
  DEVICE_DAILY_BUDGET?: string;
  /** Dollars a subscription (with its family) may spend per UTC month; defaults to DEFAULT_SUBSCRIPTION_MONTHLY_BUDGET. */
  SUBSCRIPTION_MONTHLY_BUDGET?: string;
  /** Opens the cost dashboard. Without it the dashboard doesn't exist. */
  ADMIN_TOKEN?: string;
  /** D1 database of post-reading improvement (src/improve.ts). Optional: without it nothing is improved. */
  IMPROVE?: ImproveDatabase;
  /** D1 database of accounts and their shelves (src/accounts.ts). Optional: without it nobody can sign in. */
  ACCOUNTS?: AccountDatabase;
  /** Sign in with Apple private key (.p8 contents), for revoking access when an account is deleted. */
  APPLE_SIGNIN_KEY?: string;
  /** Key ID of APPLE_SIGNIN_KEY. */
  APPLE_SIGNIN_KEY_ID?: string;
  /** Apple Team ID; defaults to the prefix of APP_ID. */
  APPLE_TEAM_ID?: string;
  /** DeviceCheck key id and the .p8 file's contents (secrets). Without them a reinstall resets the free allowance. */
  DEVICECHECK_KEY_ID?: string;
  DEVICECHECK_PRIVATE_KEY?: string;
}

export interface RequestOptions {
  /** Test-only: the App Attest root to trust instead of Apple's. */
  rootCertificate?: Uint8Array;
  /** Keeps background work (gap logging) alive after the response is sent. */
  waitUntil?: (promise: Promise<unknown>) => void;
  /** Test-only: the App Store root to trust instead of Apple Root CA - G3. */
  appStoreRoot?: Uint8Array;
  /** Test-only: a DeviceCheck stand-in (null: not configured). */
  deviceCheck?: DeviceCheck | null;
}

let catalogCache: { json: string; catalog: SoundCatalog } | null = null;

/** The analysis catalog for the current library, rebuilt only when it changes. */
async function currentCatalog(env: Env): Promise<SoundCatalog> {
  const { manifest, json } = await loadManifest(env.SOUNDS);
  if (catalogCache?.json !== json) {
    catalogCache = { json, catalog: new SoundCatalog(mergedCatalog(manifest)) };
  }
  return catalogCache.catalog;
}

/** Counts sounds the library lacks, after the response if the runtime allows. */
async function logMissing(env: Env, options: RequestOptions, missing: SoundGap[], subject: string) {
  if (!env.GAPS || missing.length === 0) return;
  const logging = recordGaps(env.GAPS, missing, subject).catch((e) =>
    console.warn("gap logging failed", e instanceof Error ? e.message : e),
  );
  if (options.waitUntil) options.waitUntil(logging);
  else await logging;
}

async function sessionFrom(request: Request, env: Env): Promise<Session | null> {
  const auth = request.headers.get("Authorization") ?? "";
  const token = auth.startsWith("Bearer ") ? auth.slice(7) : "";
  return token ? verifySessionToken(env.TOKEN_SECRET, token) : null;
}

async function serveSound(file: string, env: Env): Promise<Response> {
  // Files are content-hashed, so the edge cache can keep them forever.
  // (The Cache API is a no-op on workers.dev; it works on a custom domain.)
  const edgeCache = typeof caches !== "undefined" ? (caches as unknown as { default: Cache }).default : null;
  const cacheKey = new Request(`https://sound-cache.internal/${file}`);
  const hit = await edgeCache?.match(cacheKey);
  if (hit) return hit;

  const object = await env.SOUNDS?.get(SOUND_PREFIX + file);
  if (!object?.body) return error(404, "not found");
  const response = new Response(object.body, {
    headers: {
      "Content-Type": "audio/mp4",
      "Content-Length": String(object.size),
      "Cache-Control": "public, max-age=31536000, immutable",
      ETag: object.httpEtag,
    },
  });
  if (edgeCache) await edgeCache.put(cacheKey, response.clone());
  return response;
}

const MAX_BODY_BYTES = 32 * 1024;
/** A page with its picture (base64 JPEG). */
const MAX_PAGE_BODY_BYTES = 512 * 1024;
/** Every page's text, up to 60 pages. */
const MAX_BOOK_BODY_BYTES = 128 * 1024;
const APPLE_ROOT_DER = pemToDer(APPLE_APP_ATTEST_ROOT_PEM);
const APPLE_STORE_ROOT_DER = pemToDer(APPLE_ROOT_CA_G3_PEM);

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

function error(status: number, message: string): Response {
  return json({ error: message }, status);
}

async function readJson(request: Request, maxBytes = MAX_BODY_BYTES): Promise<Record<string, unknown> | null> {
  const declared = Number(request.headers.get("Content-Length") ?? 0);
  if (declared > maxBytes) return null;
  const text = await request.text();
  if (textEncoder.encode(text).length > maxBytes) return null;
  try {
    const parsed = JSON.parse(text);
    return typeof parsed === "object" && parsed !== null ? parsed : null;
  } catch {
    return null;
  }
}

function clientIp(request: Request): string {
  return request.headers.get("CF-Connecting-IP") ?? "local";
}

function keyStoreKey(keyId: string): string {
  return `key:${keyId}`;
}

function dailyCap(env: Env): number {
  const cap = Number(env.DAILY_TOKEN_CAP);
  return Number.isFinite(cap) && cap > 0 ? cap : DEFAULT_DAILY_TOKEN_CAP;
}

function budget(value: string | undefined, fallback: number): number {
  const n = Number(value);
  return value !== undefined && value.trim() !== "" && Number.isFinite(n) && n > 0 ? n : fallback;
}

/** One lookup of a session's Plus per request: several checks ask. */
const plusOfSession = new WeakMap<Session, Promise<Plus | null>>();
function plusOf(env: Env, session: Session): Promise<Plus | null> {
  let plus = plusOfSession.get(session);
  if (!plus) {
    plus = plusFor(env, session);
    plusOfSession.set(session, plus);
  }
  return plus;
}

interface AIAllowance {
  /** 429 when this device or its subscription has used its AI for now. */
  refused: Response | null;
  /** The subscription whose monthly budget this request's cost counts toward. */
  subscription: string | null;
}

/**
 * Whether the device may call the AI now: under today's token cap and
 * dollar budget, and, with Plus, its subscription under this month's
 * budget (shared with the family). Fails open if D1 does.
 */
async function aiAllowance(env: Env, session: Session, now = new Date()): Promise<AIAllowance> {
  if (!env.USAGE) return { refused: null, subscription: null };
  try {
    const today = await deviceToday(env.USAGE, session.sub, now);
    if (today.tokens >= dailyCap(env) || today.spent >= budget(env.DEVICE_DAILY_BUDGET, DEFAULT_DEVICE_DAILY_BUDGET)) {
      return { refused: json({ error: "daily limit reached", code: "daily_limit" }, 429), subscription: null };
    }
    const subscription = (await plusOf(env, session))?.subscription.id ?? null;
    if (
      subscription &&
      (await subscriptionSpentThisMonth(env.USAGE, subscription, now)) >= budget(env.SUBSCRIPTION_MONTHLY_BUDGET, DEFAULT_SUBSCRIPTION_MONTHLY_BUDGET)
    ) {
      return {
        refused: json({ error: "this month's AI for the subscription is used up", code: "plan_limit", resetsAt: nextMonth(now) }, 429),
        subscription,
      };
    }
    return { refused: null, subscription };
  } catch (e) {
    console.warn("usage lookup failed", e instanceof Error ? e.message : e);
    return { refused: null, subscription: null };
  }
}

/** Collects one request's token counts and stores them after the response. */
function usageMeter(env: Env, options: RequestOptions, session: Session, endpoint: string, subscription: string | null) {
  const entries: UsageEntry[] = [];
  return {
    onUsage: (usage: UsageEntry["usage"], model: string) => {
      entries.push({ endpoint, model, usage });
    },
    flush: async () => {
      if (env.USAGE && entries.length) await background(options, recordUsage(env.USAGE, entries, session.sub, new Date(), subscription), "usage");
    },
  };
}

/** Constant-time comparison, so the admin token can't be guessed by timing. */
function sameSecret(a: string, b: string): boolean {
  const x = textEncoder.encode(a);
  const y = textEncoder.encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

function isAdmin(request: Request, env: Env): boolean {
  if (!env.ADMIN_TOKEN) return false;
  const auth = request.headers.get("Authorization") ?? "";
  if (auth.startsWith("Bearer ")) return sameSecret(auth.slice(7), env.ADMIN_TOKEN);
  if (auth.startsWith("Basic ")) {
    try {
      const decoded = atob(auth.slice(6));
      return sameSecret(decoded.slice(decoded.indexOf(":") + 1), env.ADMIN_TOKEN);
    } catch {
      return false;
    }
  }
  return false;
}

async function serveUsage(request: Request, env: Env, html: boolean): Promise<Response> {
  if (!env.ADMIN_TOKEN) return error(404, "not found");
  if (!(await env.AUTH_LIMITER.limit({ key: clientIp(request) })).success) return error(429, "rate limited");
  if (!isAdmin(request, env)) {
    const response = error(401, "admin token required");
    if (html) response.headers.set("WWW-Authenticate", 'Basic realm="PageChime costs", charset="UTF-8"');
    return response;
  }
  const requested = Number(new URL(request.url).searchParams.get("days") ?? 14);
  const days = Number.isInteger(requested) ? Math.min(Math.max(requested, 1), 90) : 14;
  if (!env.USAGE) return error(404, "no usage database");
  const report = await usageReport(env.USAGE, days, dailyCap(env));
  if (!html) return json(report);
  return new Response(usagePage(report), {
    headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store", "X-Frame-Options": "DENY" },
  });
}

export async function handleRequest(request: Request, env: Env, options: RequestOptions = {}) {
  const { pathname } = new URL(request.url);

  if (request.method === "GET" && pathname === "/v1/health") {
    return json({ ok: true });
  }

  if (request.method === "GET" && (pathname === "/admin/usage" || pathname === "/v1/admin/usage")) {
    return serveUsage(request, env, pathname === "/admin/usage");
  }

  if (pathname.startsWith("/v1/improve/") || pathname === "/v1/admin/improve") {
    return serveImprove(request, env, pathname);
  }
  const accountResponse = await handleAccountRequest(request, env, options);
  if (accountResponse) return accountResponse;
  const familyResponse = await handleFamilyRequest(request, env);
  if (familyResponse) return familyResponse;

  if (request.method === "GET" && (pathname === "/v1/library" || pathname.startsWith("/v1/sounds/"))) {
    const session = await sessionFrom(request, env);
    if (!session) return error(401, "session invalid or expired");
    if (!(await env.SOUNDS_LIMITER.limit({ key: session.sub })).success) return error(429, "rate limited");

    if (pathname === "/v1/library") {
      const { json: body, etag } = await loadManifest(env.SOUNDS);
      const headers: Record<string, string> = { "Content-Type": "application/json", "Cache-Control": "no-cache" };
      if (etag) {
        headers.ETag = etag;
        if (request.headers.get("If-None-Match") === etag) return new Response(null, { status: 304, headers });
      }
      return new Response(body, { headers });
    }

    let file: string;
    try {
      file = decodeURIComponent(pathname.slice("/v1/sounds/".length));
    } catch {
      return error(404, "not found"); // malformed percent-encoding
    }
    if (!FILE_PATTERN.test(file)) return error(404, "not found");
    return serveSound(file, env);
  }
  const bookPath = pathname.match(/^\/v1\/books\/(\d{13})(\/pages)?$/);
  if (bookPath && request.method === "GET" && !bookPath[2]) {
    const session = await sessionFrom(request, env);
    if (!session) return error(401, "session invalid or expired");
    if (!(await env.SOUNDS_LIMITER.limit({ key: session.sub })).success) return error(429, "rate limited");
    const language = bookLanguage(new URL(request.url).searchParams.get("language"));
    if (!isValidISBN(bookPath[1]) || !language) return error(400, "a valid ISBN and language are required");
    if (!env.BOOKS) return error(404, "not found");
    try {
      const book = await loadSharedBook(env.BOOKS, bookPath[1], language);
      if (!book) return error(404, "not found");
      // Improvements by other families since the version this phone has, and
      // the credits; a lookup that fails still returns the plan.
      const since = new URL(request.url).searchParams.get("since");
      const contributor = await contributorOf(await improveOwnerOf(session.sub), bookPath[1], language);
      const updates = await sharedUpdates(env.BOOKS, bookPath[1], language, {
        since: since !== null && /^\d{1,6}$/.test(since) ? Number(since) : undefined,
        contributor,
      }).catch((e) => {
        console.warn("shared updates lookup failed", e instanceof Error ? e.message : e);
        return {};
      });
      return json({ ...book, ...updates });
    } catch (e) {
      console.warn("shared book lookup failed", e instanceof Error ? e.message : e);
      return error(404, "not found");
    }
  }
  if (request.method !== "POST") return error(404, "not found");

  switch (pathname) {
    case "/v1/challenge": {
      if (!(await env.AUTH_LIMITER.limit({ key: clientIp(request) })).success) return error(429, "rate limited");
      return json({ challenge: await createChallenge(env.TOKEN_SECRET) });
    }

    case "/v1/attest": {
      if (!(await env.AUTH_LIMITER.limit({ key: clientIp(request) })).success) return error(429, "rate limited");
      const body = await readJson(request);
      const { keyId, attestation, challenge } = body ?? {};
      if (typeof keyId !== "string" || typeof attestation !== "string" || typeof challenge !== "string") {
        return error(400, "keyId, attestation and challenge are required");
      }
      if (!(await useChallenge(env, challenge))) return error(401, "challenge invalid or expired");
      if (await env.DEVICE_KEYS.get(keyStoreKey(keyId))) return error(409, "key already attested");

      let attested: AttestedKey;
      try {
        attested = await verifyAttestation({
          keyId,
          attestation: fromBase64(attestation),
          clientDataHash: await sha256(textEncoder.encode(challenge)),
          appId: env.APP_ID,
          rootCertificate: options.rootCertificate ?? APPLE_ROOT_DER,
        });
      } catch (e) {
        if (e instanceof AttestationError) return error(401, `attestation rejected: ${e.message}`);
        throw e;
      }
      await env.DEVICE_KEYS.put(keyStoreKey(keyId), JSON.stringify(attested));
      return json(await createSessionToken(env.TOKEN_SECRET, keyId, undefined, await accountForDevice(env, keyId)));
    }

    case "/v1/assert": {
      if (!(await env.AUTH_LIMITER.limit({ key: clientIp(request) })).success) return error(429, "rate limited");
      const body = await readJson(request);
      const { keyId, assertion, challenge } = body ?? {};
      if (typeof keyId !== "string" || typeof assertion !== "string" || typeof challenge !== "string") {
        return error(400, "keyId, assertion and challenge are required");
      }
      if (!(await useChallenge(env, challenge))) return error(401, "challenge invalid or expired");

      const stored = await env.DEVICE_KEYS.get(keyStoreKey(keyId));
      // 404 tells the app to generate and attest a new key.
      if (!stored) return error(404, "unknown key");
      const key = JSON.parse(stored) as AttestedKey;

      let counter: number;
      try {
        counter = await verifyAssertion({
          assertion: fromBase64(assertion),
          clientDataHash: await sha256(textEncoder.encode(challenge)),
          key,
          appId: env.APP_ID,
        });
      } catch (e) {
        if (e instanceof AttestationError) return error(401, `assertion rejected: ${e.message}`);
        throw e;
      }
      await env.DEVICE_KEYS.put(keyStoreKey(keyId), JSON.stringify({ ...key, counter }));
      return json(await createSessionToken(env.TOKEN_SECRET, keyId, undefined, await accountForDevice(env, keyId)));
    }

    case "/v1/dev-session": {
      if (env.ALLOW_DEV_SESSIONS !== "true") return error(404, "not found");
      if (!(await env.AUTH_LIMITER.limit({ key: clientIp(request) })).success) return error(429, "rate limited");
      // The app may name a stable development device, so signing in
      // survives a new session.
      const named = (await readJson(request))?.device;
      const id =
        typeof named === "string" && /^[A-Za-z0-9_-]{8,64}$/.test(named)
          ? named
          : toBase64Url(crypto.getRandomValues(new Uint8Array(9)));
      return json(await createSessionToken(env.TOKEN_SECRET, `dev:${id}`, undefined, await accountForDevice(env, `dev:${id}`)));
    }

    case "/v1/plan": {
      const session = await sessionFrom(request, env);
      if (!session) return error(401, "session invalid or expired");
      if (!(await env.SOUNDS_LIMITER.limit({ key: session.sub })).success) return error(429, "rate limited");
      const body = await readJson(request);
      return planResponse(env, options, session, body?.deviceToken);
    }

    case "/v1/subscription": {
      const session = await sessionFrom(request, env);
      if (!session) return error(401, "session invalid or expired");
      if (!(await env.AUTH_LIMITER.limit({ key: clientIp(request) })).success) return error(429, "rate limited");
      const body = await readJson(request, MAX_TRANSACTION_BYTES);
      if (typeof body?.transaction !== "string") return error(400, "transaction is required");
      if (!env.USAGE) return error(503, "subscriptions unavailable");
      let transaction;
      try {
        transaction = await verifyTransaction(body.transaction, {
          rootCertificate: options.appStoreRoot ?? APPLE_STORE_ROOT_DER,
          bundleId: bundleId(env),
          allowXcode: env.ALLOW_DEV_SESSIONS === "true",
        });
      } catch (e) {
        if (e instanceof TransactionError) return error(400, `transaction rejected: ${e.message}`);
        throw e;
      }
      if (!productIds(env).includes(transaction.productId)) return error(400, "transaction rejected: unknown product");
      const linked = await saveSubscription(env.USAGE, await ownerOf(session), transaction, freeTier(env).devicesPerSubscription);
      if (!linked.ok) return json({ error: "this subscription is in use on too many devices", code: linked.reason }, 409);
      return planResponse(env, options, session, body.deviceToken);
    }

    case "/v1/appstore/notifications": {
      // App Store Server Notifications V2 (set this URL in App Store
      // Connect): renewals, expiries, refunds and revocations, so a refunded
      // subscription stops even if no phone tells us.
      if (request.method !== "POST") return error(404, "not found");
      if (!(await env.AUTH_LIMITER.limit({ key: clientIp(request) })).success) return error(429, "rate limited");
      if (!env.USAGE) return error(503, "subscriptions unavailable");
      const body = await readJson(request, MAX_TRANSACTION_BYTES * 3);
      if (typeof body?.signedPayload !== "string") return error(400, "signedPayload is required");
      let notification;
      try {
        notification = await verifyNotification(body.signedPayload, {
          rootCertificate: options.appStoreRoot ?? APPLE_STORE_ROOT_DER,
          bundleId: bundleId(env),
          allowXcode: env.ALLOW_DEV_SESSIONS === "true",
        });
      } catch (e) {
        if (e instanceof TransactionError) return error(400, `notification rejected: ${e.message}`);
        throw e;
      }
      const transaction = notification.transaction;
      if (transaction && productIds(env).includes(transaction.productId)) await updateSubscription(env.USAGE, transaction);
      console.log(`app store notification ${notification.type}${notification.subtype ? `/${notification.subtype}` : ""}`);
      return json({ ok: true });
    }

    case "/v1/analyze": {
      const session = await sessionFrom(request, env);
      if (!session) return error(401, "session invalid or expired");
      if (!(await env.DEVICE_LIMITER.limit({ key: session.sub })).success) return error(429, "rate limited");

      const analyzeBody = await readJson(request);
      const analyzeRequest = parseAnalyzeRequest(analyzeBody);
      if (!analyzeRequest) return error(400, "text is required");
      const allowance = await aiAllowance(env, session);
      if (allowance.refused) return allowance.refused;
      const refused = await liveReadingRefused(env, session, analyzeBody?.reading);
      if (refused) return refused;
      const meter = usageMeter(env, options, session, "analyze", allowance.subscription);

      try {
        const { missing, ...result } = await analyzeWithOpenAI(analyzeRequest, {
          apiKey: env.OPENAI_API_KEY,
          model: env.OPENAI_MODEL || "gpt-4o-mini",
          catalog: await currentCatalog(env),
          onUsage: meter.onUsage,
        });
        await logMissing(env, options, missing, session.sub);
        // The app tells the reader which words have no sound yet.
        if (missing.length === 0) return json(result);
        return json({ ...result, missing: missing.map(({ kind, trigger }) => ({ kind, trigger: trigger ?? "" })) });
      } catch (e) {
        if (e instanceof UpstreamError) {
          console.warn(`analyze failed: ${e.message}`);
          return error(e.status, e.message);
        }
        throw e;
      } finally {
        await meter.flush();
      }
    }

    case "/v1/analyze-page": {
      const session = await sessionFrom(request, env);
      if (!session) return error(401, "session invalid or expired");
      if (!(await env.DEVICE_LIMITER.limit({ key: session.sub })).success) return error(429, "rate limited");

      const pageBody = await readJson(request, MAX_PAGE_BODY_BYTES);
      const pageRequest = parsePageRequest(pageBody);
      if (!pageRequest) return error(400, "text or image is required");
      const allowance = await aiAllowance(env, session);
      if (allowance.refused) return allowance.refused;
      const pictureSkipped = await skipPictureIfUsedUp(env, options, session, pageBody?.scan, pageRequest);
      if (pictureSkipped && !pageRequest.text.trim()) return json(NOTHING_ON_THE_PAGE);
      const meter = usageMeter(env, options, session, "analyze-page", allowance.subscription);

      try {
        const { missing, ...result } = await analyzePageWithOpenAI(pageRequest, {
          apiKey: env.OPENAI_API_KEY,
          model: bookModel(env),
          catalog: await currentCatalog(env),
          onUsage: meter.onUsage,
        });
        await logMissing(env, options, missing, session.sub);
        return json(pictureSkipped ? { ...result, pictureSkipped } : result);
      } catch (e) {
        if (e instanceof UpstreamError) {
          console.warn(`page analysis failed: ${e.message}`);
          return error(e.status, e.message);
        }
        throw e;
      } finally {
        await meter.flush();
      }
    }

    case "/v1/book/overview": {
      const session = await sessionFrom(request, env);
      if (!session) return error(401, "session invalid or expired");
      if (!(await env.DEVICE_LIMITER.limit({ key: session.sub })).success) return error(429, "rate limited");

      const body = await readJson(request, MAX_BOOK_BODY_BYTES);
      const overviewRequest = parseOverviewRequest(body);
      if (!overviewRequest) return error(400, "pages are required");
      const isbn = typeof body?.isbn === "string" && isValidISBN(body.isbn) ? body.isbn : null;
      const language = bookLanguage(body?.language);
      const allowance = await aiAllowance(env, session);
      const capped = allowance.refused ?? (await freeDailyRefused(env, session, "overviews"));
      if (capped) return capped;
      const meter = usageMeter(env, options, session, "book-overview", allowance.subscription);

      try {
        const overview = await overviewWithOpenAI(overviewRequest, {
          apiKey: env.OPENAI_API_KEY,
          model: bookModel(env),
          catalog: await currentCatalog(env),
          onUsage: meter.onUsage,
        });
        if (isbn && language && env.BOOKS) {
          await background(options, saveOverview(env.BOOKS, isbn, language, overview), "overview");
        }
        return json(overview);
      } catch (e) {
        if (e instanceof UpstreamError) {
          console.warn(`overview failed: ${e.message}`);
          return error(e.status, e.message);
        }
        throw e;
      } finally {
        await meter.flush();
      }
    }

    case "/v1/book/predict": {
      const session = await sessionFrom(request, env);
      if (!session) return error(401, "session invalid or expired");
      if (!(await env.DEVICE_LIMITER.limit({ key: session.sub })).success) return error(429, "rate limited");
      const coverRequest = parseCoverRequest(await readJson(request, MAX_PAGE_BODY_BYTES));
      if (!coverRequest) return error(400, "title or image is required");
      const allowance = await aiAllowance(env, session);
      const capped = allowance.refused ?? (await freeDailyRefused(env, session, "coverGuesses"));
      if (capped) return capped;
      const meter = usageMeter(env, options, session, "book-predict", allowance.subscription);
      try {
        return json(
          await predictFromCoverWithOpenAI(coverRequest, {
            apiKey: env.OPENAI_API_KEY,
            model: bookModel(env),
            catalog: await currentCatalog(env),
            onUsage: meter.onUsage,
          }),
        );
      } catch (e) {
        if (e instanceof UpstreamError) {
          console.warn(`cover prediction failed: ${e.message}`);
          return error(e.status, e.message);
        }
        throw e;
      } finally {
        await meter.flush();
      }
    }

    default: {
      if (!bookPath?.[2]) return error(404, "not found");
      // POST /v1/books/<isbn>/pages: a page analyzed as usual, then added to
      // the book's shared plan.
      const session = await sessionFrom(request, env);
      if (!session) return error(401, "session invalid or expired");
      if (!(await env.DEVICE_LIMITER.limit({ key: session.sub })).success) return error(429, "rate limited");
      const body = await readJson(request, MAX_PAGE_BODY_BYTES);
      const language = bookLanguage(body?.language);
      const pageRequest: PageRequest | null = parsePageRequest(body);
      if (!isValidISBN(bookPath[1]) || !language || !pageRequest?.pageNumber) {
        return error(400, "a valid ISBN, language, page number and text or image are required");
      }
      const allowance = await aiAllowance(env, session);
      if (allowance.refused) return allowance.refused;
      const pictureSkipped = await skipPictureIfUsedUp(env, options, session, body?.scan, pageRequest);
      if (pictureSkipped && !pageRequest.text.trim()) return json(NOTHING_ON_THE_PAGE);
      const meter = usageMeter(env, options, session, "book-page", allowance.subscription);
      try {
        const { missing, ...result } = await analyzePageWithOpenAI(pageRequest, {
          apiKey: env.OPENAI_API_KEY,
          model: bookModel(env),
          catalog: await currentCatalog(env),
          onUsage: meter.onUsage,
        });
        await logMissing(env, options, missing, session.sub);
        if (env.BOOKS) {
          await background(
            options,
            savePage(env.BOOKS, bookPath[1], language, pageRequest.pageNumber, pageRequest.text, { ...result, missing }, new Date(), true, await deviceHash(session.sub)),
            "shared page",
          );
        }
        return json(pictureSkipped ? { ...result, pictureSkipped } : result);
      } catch (e) {
        if (e instanceof UpstreamError) {
          console.warn(`page analysis failed: ${e.message}`);
          return error(e.status, e.message);
        }
        throw e;
      } finally {
        await meter.flush();
      }
    }
  }
}

/** Post-reading improvement: /v1/improve/... (src/improve.ts). */
async function serveImprove(request: Request, env: Env, pathname: string): Promise<Response> {
  if (pathname === "/v1/admin/improve") {
    if (request.method !== "GET" || !env.ADMIN_TOKEN) return error(404, "not found");
    if (!(await env.AUTH_LIMITER.limit({ key: clientIp(request) })).success) return error(429, "rate limited");
    if (!isAdmin(request, env)) return error(401, "admin token required");
    if (!env.IMPROVE) return error(404, "no improvement database");
    const requested = Number(new URL(request.url).searchParams.get("days") ?? 30);
    const days = Number.isInteger(requested) ? Math.min(Math.max(requested, 1), 90) : 30;
    return json(await improveReport(env.IMPROVE, improveConfig(env), days));
  }
  const session = await sessionFrom(request, env);
  if (!session) return error(401, "session invalid or expired");
  if (!(await env.DEVICE_LIMITER.limit({ key: session.sub })).success) return error(429, "rate limited");
  if (!env.IMPROVE) return error(404, "not found");
  const db = env.IMPROVE;
  const owner = await improveOwnerOf(session.sub);
  const config = improveConfig(env);

  const bookPath = pathname.match(/^\/v1\/improve\/books\/([0-9A-Fa-f-]{36})$/);
  if (bookPath) {
    if (request.method === "GET") {
      const plan = await loadPlan(db, owner, bookPath[1]);
      return plan ? json(plan) : error(404, "not found");
    }
    if (request.method === "DELETE") return json({ deleted: await deleteBook(db, owner, bookPath[1], env.BOOKS) });
    return error(404, "not found");
  }
  if (request.method !== "POST") return error(404, "not found");

  switch (pathname) {
    case "/v1/improve/check": {
      const check = parseCheck(await readJson(request));
      if (!check) return error(400, "a book and readings with their counts are required");
      return json(await checkBook(db, owner, check, config, new Date(), await privateLimits(env, session)));
    }
    case "/v1/improve/upload": {
      // Improvement is paid for like any analysis: not past today's cap.
      const allowance = await aiAllowance(env, session);
      if (allowance.refused) return allowance.refused;
      const upload = parseUpload(await readJson(request, MAX_UPLOAD_BYTES));
      if (!upload) return error(400, "a book, readings and a retention are required");
      return json(await storeUpload(db, owner, upload, config, new Date(), await privateLimits(env, session)));
    }
    case "/v1/improve/retention": {
      const retention = parseRetention((await readJson(request))?.retention);
      if (!retention) return error(400, "retention must be 7d or 30d");
      return json({ updated: await changeRetention(db, owner, retention) });
    }
    case "/v1/improve/forget": {
      return json({ deleted: await forgetUploads(db, owner) });
    }
    case "/v1/improve/share": {
      const share = (await readJson(request))?.share;
      if (typeof share !== "boolean") return error(400, "share must be true or false");
      return json(await setSharing(db, owner, share, env.BOOKS));
    }
    default:
      return error(404, "not found");
  }
}

/** The cron trigger: post-reading improvement in the background. */
export async function handleScheduled(env: Env, now = new Date()) {
  if (!env.IMPROVE || !env.OPENAI_API_KEY) return null;
  const result = await runImprovements(env.IMPROVE, {
    apiKey: env.OPENAI_API_KEY,
    model: bookModel(env),
    catalog: await currentCatalog(env),
    usage: env.USAGE,
    books: env.BOOKS,
    sharing: sharingConfig(env),
    now,
  });
  console.log(`improve: expired=${result.expired} done=${result.done} failed=${result.failed} submitted=${result.submitted ?? "-"}`);
  return result;
}

function bookLanguage(value: unknown): BookLanguage | null {
  return planLanguage(value);
}

/** Storage that shouldn't hold up or fail the response. */
async function background(options: RequestOptions, work: Promise<unknown>, label: string) {
  const guarded = work.catch((e) => console.warn(`${label} not saved`, e instanceof Error ? e.message : e));
  if (options.waitUntil) options.waitUntil(guarded);
  else await guarded;
}

function bookModel(env: Env): string {
  return env.OPENAI_BOOK_MODEL || env.OPENAI_MODEL || "gpt-4o-mini";
}

/** A signed transaction with its three certificates is about 4 KB. */
const MAX_TRANSACTION_BYTES = 16 * 1024;

/** A page with no words whose picture can't be analyzed: nothing to play. */
const NOTHING_ON_THE_PAGE = { cues: [], ambience: null, upcoming: [], elements: [], arrival: null, pictureSkipped: true };

/** "GY7SG2DH82.com.cliffdao.pagechime" → "com.cliffdao.pagechime". */
function bundleId(env: Env): string {
  return env.APP_ID.slice(env.APP_ID.indexOf(".") + 1);
}

function teamId(env: Env): string {
  return env.APP_ID.slice(0, Math.max(0, env.APP_ID.indexOf(".")));
}

let warnedNoDeviceCheck = false;

function deviceCheckFor(env: Env, options: RequestOptions): DeviceCheck | null {
  if (options.deviceCheck !== undefined) return options.deviceCheck;
  const client = deviceCheckClient({ keyId: env.DEVICECHECK_KEY_ID, privateKey: env.DEVICECHECK_PRIVATE_KEY, teamId: teamId(env) });
  if (!client && !warnedNoDeviceCheck) {
    warnedNoDeviceCheck = true;
    console.warn("DeviceCheck not configured (DEVICECHECK_KEY_ID, DEVICECHECK_PRIVATE_KEY): a reinstall resets the free allowance");
  }
  return client;
}

/** Development App Attest keys (and dev sessions) get development DeviceCheck tokens. */
async function deviceCheckEnvironment(env: Env, session: Session): Promise<DeviceCheckEnvironment> {
  if (session.sub.startsWith("dev:")) return "development";
  try {
    const stored = await env.DEVICE_KEYS.get(keyStoreKey(session.sub));
    if (stored && (JSON.parse(stored) as AttestedKey).environment === "development") return "development";
  } catch {
    // Production by default.
  }
  return "production";
}

async function planResponse(env: Env, options: RequestOptions, session: Session, deviceToken: unknown): Promise<Response> {
  if (!env.USAGE) return error(503, "plans unavailable");
  const token = typeof deviceToken === "string" && deviceToken.length > 0 && deviceToken.length < 8192 ? deviceToken : undefined;
  const plus = await plusFor(env, session);
  const plan = await currentPlan(
    env.USAGE,
    await ownerOf(session),
    env,
    { client: deviceCheckFor(env, options), token, environment: await deviceCheckEnvironment(env, session) },
    new Date(),
    plus?.through === "family" ? plus.subscription : null,
  );
  return json(plan);
}

/** Whether free limits apply to this session's owner. Fails open (no limits) if D1 does. */
async function limitedOwner(env: Env, session: Session): Promise<string | null> {
  if (!env.USAGE || !limitsEnforced(env)) return null;
  try {
    return (await plusOf(env, session)) ? null : await ownerOf(session);
  } catch (e) {
    console.warn("plan lookup failed", e instanceof Error ? e.message : e);
    return null;
  }
}

/** The free plan's limits on improvements that aren't shared, or null for a subscriber. */
async function privateLimits(env: Env, session: Session): Promise<PrivateLimits | null> {
  if (!(await limitedOwner(env, session))) return null;
  const tier = freeTier(env);
  return { perBook: tier.privateImprovementsPerBook, perMonth: tier.privateImprovementsPerMonth };
}

/**
 * Live analysis on the free plan. Reading without a book: the first few
 * readings a day. Reading a photographed book or its cover: many more, but
 * not without end. A request that doesn't say which reading it is counts
 * as one reading without a book.
 */
async function liveReadingRefused(env: Env, session: Session, reading: unknown): Promise<Response | null> {
  const owner = await limitedOwner(env, session);
  if (!owner) return null;
  const fields = typeof reading === "object" && reading !== null ? (reading as Record<string, unknown>) : {};
  const id = typeof fields.id === "string" && fields.id.length > 0 && fields.id.length <= 64 ? fields.id : "unspecified";
  const ofBook = fields.mode === "wholeBook" || fields.mode === "cover";
  const tier = freeTier(env);
  const limit = ofBook ? tier.bookReadingsPerDay : tier.liveReadingsPerDay;
  try {
    const allowed = ofBook
      ? await allowDailyUse(env.USAGE!, owner, "bookReading", id, limit)
      : await allowLiveReading(env.USAGE!, owner, id, limit);
    if (allowed) return null;
  } catch (e) {
    console.warn("free reading lookup failed", e instanceof Error ? e.message : e);
    return null;
  }
  return json(
    { error: "free live analysis used up for today", code: "free_limit", limit: ofBook ? "bookReadings" : "liveReadings", perDay: limit },
    429,
  );
}

/** A few free cover guesses and book overviews a day; 429 past that. */
async function freeDailyRefused(env: Env, session: Session, kind: "coverGuesses" | "overviews"): Promise<Response | null> {
  const owner = await limitedOwner(env, session);
  if (!owner) return null;
  const tier = freeTier(env);
  const limit = kind === "coverGuesses" ? tier.coverGuessesPerDay : tier.overviewsPerDay;
  try {
    if (await allowDailyUse(env.USAGE!, owner, kind, crypto.randomUUID(), limit)) return null;
  } catch (e) {
    console.warn("free daily lookup failed", e instanceof Error ? e.message : e);
    return null;
  }
  return json({ error: "free use used up for today", code: "free_limit", limit: kind, perDay: limit }, 429);
}

/**
 * Pictures of a new book: free for a few books a month. Past that the page
 * is analyzed from its words only. Returns whether the picture was dropped.
 */
async function skipPictureIfUsedUp(env: Env, options: RequestOptions, session: Session, scan: unknown, page: PageRequest): Promise<boolean> {
  if (!page.image) return false;
  const owner = await limitedOwner(env, session);
  if (!owner) return false;
  // The app sends the book's id; without one (older app) its pictures count as one book.
  const scanId = typeof scan === "string" && scan.length > 0 && scan.length <= 64 ? scan : "unspecified";
  const tier = freeTier(env);
  try {
    // With DeviceCheck on, a device must have shown it this month, or a
    // reinstall could start the month over.
    const checked = !deviceCheckFor(env, options) || (await deviceCheckAllowsFreeScans(env.USAGE!, owner));
    if (
      checked &&
      (await allowBookScan(env.USAGE!, owner, scanId, tier.bookScansPerMonth)) &&
      // One scan id for every book would be one free book.
      (await countScanPicture(env.USAGE!, owner, scanId, tier.picturesPerScan))
    ) {
      return false;
    }
  } catch (e) {
    console.warn("free scan lookup failed", e instanceof Error ? e.message : e);
    return false;
  }
  page.image = null;
  return true;
}

export default {
  async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    try {
      return await handleRequest(request, env, { waitUntil: (promise) => ctx.waitUntil(promise) });
    } catch (e) {
      console.error("unhandled error", e instanceof Error ? e.message : e);
      return error(500, "internal error");
    }
  },

  async scheduled(_controller: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
    ctx.waitUntil(
      handleScheduled(env).catch((e) => console.error("scheduled improvement failed", e instanceof Error ? e.message : e)),
    );
  },
};
