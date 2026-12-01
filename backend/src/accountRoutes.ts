/**
 * Account endpoints (Sign in with Apple, the cloud bookshelf, deleting the
 * account). All of them need a device session first (App Attest, as for
 * analysis); signing in links that device to an account, and later session
 * tokens for the device carry the account (`acct`).
 *
 *   POST   /v1/auth/apple   {identityToken, challenge, authorizationCode?}
 *                            → {token, expiresIn, account, created}
 *   POST   /v1/auth/signout → {token, expiresIn} (a session without the account)
 *   GET    /v1/account      → {account: {id, createdAt, shelves}}
 *   DELETE /v1/account      → deletes the account and all its data (and this
 *                             phone's readings waiting for improvement); revokes
 *                             Sign in with Apple; leaves its family (src/families.ts)
 *                             → {deleted, appleAccess, family, token, expiresIn}
 *   GET    /v1/shelves/<shelf>/books          → {books: [{id, modifiedAt, deleted}]}
 *   GET    /v1/shelves/<shelf>/books/<book>   → {id, modifiedAt, deleted, book, cover}
 *   PUT    /v1/shelves/<shelf>/books/<book>   {modifiedAt, book, cover?} → {id, modifiedAt, result}
 *   DELETE /v1/shelves/<shelf>/books/<book>?modifiedAt= → {id, modifiedAt, result}
 *
 * A device that isn't signed in (or whose account is gone) gets
 * 403 {code: "signed_out"} from the account and shelf endpoints.
 */
import {
  accountInfo,
  deleteAccount,
  findOrCreateAccount,
  getShelfBook,
  linkDevice,
  linkedAccount,
  listShelf,
  putShelfBook,
  setAppleRefreshToken,
  shelfRole,
  unlinkDevice,
  type AccountDatabase,
} from "./accounts";
import {
  AppleAuthError,
  exchangeCode,
  nonceFor,
  openToken,
  revokeToken,
  sealToken,
  verifyIdentityToken,
  type AppleClientConfig,
} from "./appleAuth";
import { textEncoder } from "./encoding";
import { forgetAccountSubscription } from "./plans";
import { forgetUploads, ownerOf as improveOwnerOf } from "./improve";
import type { Env, RequestOptions } from "./index";
import { createSessionToken, verifyChallenge, verifySessionToken, type Session } from "./tokens";

const MAX_AUTH_BODY_BYTES = 16 * 1024;
/** A book's pages, text and plans, plus its cover thumbnail. */
const MAX_BOOK_BODY_BYTES = 384 * 1024;
const MAX_BOOK_JSON_BYTES = 256 * 1024;
/** Base64 of a ~64 KB JPEG (the app's are 240 px, a few KB). */
const MAX_COVER_CHARS = 90_000;
const BOOK_ID = /^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$/;
const SHELF_ID = /^shelf_[A-Za-z0-9_-]{16}$/;

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

export function error(status: number, message: string, code?: string): Response {
  return json(code ? { error: message, code } : { error: message }, status);
}

export const signedOut = () => error(403, "not signed in", "signed_out");

export async function readJson(request: Request, maxBytes: number): Promise<Record<string, unknown> | null> {
  const declared = Number(request.headers.get("Content-Length") ?? 0);
  if (declared > maxBytes) return null;
  const text = await request.text();
  if (textEncoder.encode(text).length > maxBytes) return null;
  try {
    const parsed = JSON.parse(text);
    return typeof parsed === "object" && parsed !== null && !Array.isArray(parsed) ? parsed : null;
  } catch {
    return null;
  }
}

export async function sessionFrom(request: Request, env: Env): Promise<Session | null> {
  const auth = request.headers.get("Authorization") ?? "";
  const token = auth.startsWith("Bearer ") ? auth.slice(7) : "";
  return token ? verifySessionToken(env.TOKEN_SECRET, token) : null;
}

/** "<Team ID>.<bundle ID>" → the bundle ID, Sign in with Apple's audience. */
export function bundleId(env: Env): string {
  return env.APP_ID.slice(env.APP_ID.indexOf(".") + 1);
}

/** The .p8 key settings, or null when they aren't all set. */
export function appleClient(env: Env): AppleClientConfig | null {
  const teamId = env.APPLE_TEAM_ID || env.APP_ID.slice(0, env.APP_ID.indexOf("."));
  if (!env.APPLE_SIGNIN_KEY || !env.APPLE_SIGNIN_KEY_ID || !teamId) return null;
  return { privateKey: env.APPLE_SIGNIN_KEY, keyId: env.APPLE_SIGNIN_KEY_ID, teamId, clientId: bundleId(env) };
}

/**
 * The account a device is signed in to, for the session tokens it gets.
 * Fails open (no account) if the database can't be read: analysis must keep
 * working.
 */
export async function accountForDevice(env: Env, subject: string): Promise<string | null> {
  if (!env.ACCOUNTS) return null;
  try {
    return await linkedAccount(env.ACCOUNTS, subject);
  } catch (e) {
    console.warn("account lookup failed", e instanceof Error ? e.message : e);
    return null;
  }
}

/** The signed-in account of a session, checked against the database (so signing out or deleting takes effect at once). */
export async function currentAccount(db: AccountDatabase, session: Session): Promise<string | null> {
  if (!session.acct) return null;
  const linked = await linkedAccount(db, session.sub);
  return linked === session.acct ? linked : null;
}

async function background(options: RequestOptions, work: Promise<unknown>, label: string) {
  const guarded = work.catch((e) => console.warn(`${label} failed`, e instanceof Error ? e.message : e));
  if (options.waitUntil) options.waitUntil(guarded);
  else await guarded;
}

/** Keeps a refresh token for revoking access later, when the .p8 key is configured. */
async function keepRefreshToken(env: Env, db: AccountDatabase, accountId: string, code: string) {
  const client = appleClient(env);
  if (!client) {
    console.warn("sign in with apple key not configured; refresh token not kept, revoking on deletion will be skipped");
    return;
  }
  const refresh = await exchangeCode(client, code);
  if (refresh) await setAppleRefreshToken(db, accountId, await sealToken(env.TOKEN_SECRET, refresh));
}

type AppleAccess = "revoked" | "skipped" | "failed";

async function revokeAppleAccess(env: Env, sealed: string | null): Promise<AppleAccess> {
  const client = appleClient(env);
  if (!client) {
    console.warn("account deleted; sign in with apple key not configured, revoke skipped");
    return "skipped";
  }
  const refresh = sealed ? await openToken(env.TOKEN_SECRET, sealed) : null;
  if (!refresh) {
    console.warn("account deleted; no apple refresh token kept, revoke skipped");
    return "skipped";
  }
  try {
    return (await revokeToken(client, refresh)) ? "revoked" : "failed";
  } catch (e) {
    console.warn("apple revoke failed", e instanceof Error ? e.message : e);
    return "failed";
  }
}

function normalizedTime(value: unknown, now: Date): string | null {
  if (typeof value !== "string") return null;
  const time = Date.parse(value);
  if (!Number.isFinite(time)) return null;
  // A phone whose clock runs ahead mustn't win every later edit.
  return new Date(Math.min(time, now.getTime())).toISOString();
}

export async function handleAccountRequest(
  request: Request,
  env: Env,
  options: RequestOptions = {},
): Promise<Response | null> {
  const url = new URL(request.url);
  const { pathname } = url;
  const isAuth = pathname === "/v1/auth/apple" || pathname === "/v1/auth/signout";
  const shelfPath = pathname.match(/^\/v1\/shelves\/([^/]+)\/books(?:\/([^/]+))?$/);
  if (!isAuth && pathname !== "/v1/account" && !shelfPath) return null;

  const session = await sessionFrom(request, env);
  if (!session) return error(401, "session invalid or expired");
  const limiter = isAuth ? env.AUTH_LIMITER : env.SOUNDS_LIMITER;
  const limitKey = isAuth ? (request.headers.get("CF-Connecting-IP") ?? "local") : session.sub;
  if (!(await limiter.limit({ key: limitKey })).success) return error(429, "rate limited");
  const db = env.ACCOUNTS;
  if (!db) return error(503, "accounts unavailable");

  if (pathname === "/v1/auth/apple") {
    if (request.method !== "POST") return error(404, "not found");
    const body = await readJson(request, MAX_AUTH_BODY_BYTES);
    const { identityToken, challenge, authorizationCode } = body ?? {};
    if (typeof identityToken !== "string" || typeof challenge !== "string") {
      return error(400, "identityToken and challenge are required");
    }
    if (!(await verifyChallenge(env.TOKEN_SECRET, challenge))) return error(401, "challenge invalid or expired");
    let appleSub: string;
    try {
      ({ sub: appleSub } = await verifyIdentityToken(identityToken, {
        audience: bundleId(env),
        nonce: await nonceFor(challenge),
      }));
    } catch (e) {
      if (e instanceof AppleAuthError) return error(401, `apple sign in rejected: ${e.message}`);
      throw e;
    }
    const { id, created } = await findOrCreateAccount(db, appleSub);
    await linkDevice(db, session.sub, id);
    if (typeof authorizationCode === "string" && authorizationCode.length > 0 && authorizationCode.length < 1024) {
      await background(options, keepRefreshToken(env, db, id, authorizationCode), "apple code exchange");
    }
    return json({
      ...(await createSessionToken(env.TOKEN_SECRET, session.sub, undefined, id)),
      account: await accountInfo(db, id),
      created,
    });
  }

  if (pathname === "/v1/auth/signout") {
    if (request.method !== "POST") return error(404, "not found");
    await unlinkDevice(db, session.sub);
    return json(await createSessionToken(env.TOKEN_SECRET, session.sub));
  }

  const accountId = await currentAccount(db, session);
  if (!accountId) return signedOut();

  if (pathname === "/v1/account") {
    if (request.method === "GET") {
      const info = await accountInfo(db, accountId);
      return info ? json({ account: info }) : signedOut();
    }
    if (request.method === "DELETE") {
      const removed = await deleteAccount(db, accountId);
      if (!removed) return signedOut();
      // Readings this phone uploaded for improvement and not yet used go too
      // (design doc 4.2). They belong to the device, not the account, so the
      // account's other phones keep theirs until they're used or expire.
      if (env.IMPROVE) await forgetUploads(env.IMPROVE, await improveOwnerOf(session.sub));
      // Its subscription no longer covers the family it was in.
      if (env.USAGE) await forgetAccountSubscription(env.USAGE, accountId);
      const appleAccess = await revokeAppleAccess(env, removed.appleRefresh);
      console.log(`account deleted; apple access ${appleAccess}`);
      // family: what happened to the account's family ("left", "handedOver", "dissolved") or null.
      return json({ deleted: true, appleAccess, family: removed.family, ...(await createSessionToken(env.TOKEN_SECRET, session.sub)) });
    }
    return error(404, "not found");
  }

  // Shelf books.
  const [, shelfId, rawBookId] = shelfPath!;
  if (!SHELF_ID.test(shelfId) || !(await shelfRole(db, shelfId, accountId))) return error(404, "not found");
  if (rawBookId === undefined) {
    if (request.method !== "GET") return error(404, "not found");
    return json({ books: await listShelf(db, shelfId) });
  }
  if (!BOOK_ID.test(rawBookId)) return error(404, "not found");
  const bookId = rawBookId.toUpperCase();

  if (request.method === "GET") {
    const book = await getShelfBook(db, shelfId, bookId);
    return book ? json(book) : error(404, "not found");
  }

  const now = new Date();
  if (request.method === "PUT") {
    const body = await readJson(request, MAX_BOOK_BODY_BYTES);
    const modifiedAt = normalizedTime(body?.modifiedAt, now);
    const book = body?.book;
    const cover = body?.cover ?? null;
    if (!modifiedAt || typeof book !== "object" || book === null || Array.isArray(book)) {
      return error(400, "modifiedAt and book are required");
    }
    if (String((book as { id?: unknown }).id ?? "").toUpperCase() !== bookId) return error(400, "book id doesn't match");
    if (textEncoder.encode(JSON.stringify(book)).length > MAX_BOOK_JSON_BYTES) return error(413, "book too large");
    if (cover !== null && (typeof cover !== "string" || cover.length > MAX_COVER_CHARS || !/^[A-Za-z0-9+/]*={0,2}$/.test(cover))) {
      return error(400, "cover must be a small base64 JPEG");
    }
    const result = await putShelfBook(db, shelfId, bookId, { modifiedAt, book, cover, by: accountId }, now);
    if (result === "full") return error(409, "shelf is full", "shelf_full");
    return json({ id: bookId, modifiedAt, result });
  }

  if (request.method === "DELETE") {
    const modifiedAt = normalizedTime(url.searchParams.get("modifiedAt") ?? now.toISOString(), now);
    if (!modifiedAt) return error(400, "modifiedAt must be a date");
    const result = await putShelfBook(db, shelfId, bookId, { modifiedAt, book: null, cover: null, by: accountId }, now);
    return json({ id: bookId, modifiedAt, result });
  }
  return error(404, "not found");
}
