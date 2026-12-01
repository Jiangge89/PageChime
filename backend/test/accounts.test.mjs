// Plain JS so it can use node:sqlite (the worker's tsconfig has no Node types).
import { DatabaseSync } from "node:sqlite";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { handleRequest } from "../src/index";
import { clientSecret, nonceFor, openToken, resetAppleKeyCache, sealToken, verifyIdentityToken } from "../src/appleAuth";
import { fromBase64, sha256, textEncoder, toBase64, toBase64Url } from "../src/encoding";
import { verifySessionToken } from "../src/tokens";
import { forgetUploads, ownerOf as improveOwnerOf } from "../src/improve";
import { putShelfBook } from "../src/accounts";
import { createAssertion, createAttestation, createAuthority, createDeviceKey, testEnv } from "./helpers";

/** D1's prepare/bind/run/all on an in-memory SQLite, so the real SQL runs. */
class SqliteDatabase {
  db = new DatabaseSync(":memory:");
  prepare(query) {
    const db = this.db;
    let values = [];
    const statement = {
      bind: (...v) => {
        values = v;
        return statement;
      },
      run: async () => ({ meta: { changes: Number(db.prepare(query).run(...values).changes) } }),
      all: async () => ({ results: db.prepare(query).all(...values).map((r) => ({ ...r })) }),
    };
    return statement;
  }
  rows(table) {
    return this.db.prepare(`SELECT * FROM ${table}`).all().map((r) => ({ ...r }));
  }
}

const BUNDLE = "com.cliffdao.pagechime";
let appleKeys;
let forgerKeys;
let p8;

beforeAll(async () => {
  appleKeys = await crypto.subtle.generateKey(
    { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true,
    ["sign", "verify"],
  );
  // Key generation is slow; done once, outside the tests' time limit.
  forgerKeys = await crypto.subtle.generateKey(
    { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true,
    ["sign"],
  );
  const ec = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", ec.privateKey));
  p8 = { pem: `-----BEGIN PRIVATE KEY-----\n${toBase64(der)}\n-----END PRIVATE KEY-----\n`, publicKey: ec.publicKey };
});

const encodeJson = (value) => toBase64Url(textEncoder.encode(JSON.stringify(value)));

/** An identity token as Apple would sign it. */
async function identityToken(claims, { kid = "test-kid", keys = appleKeys } = {}) {
  const now = Math.floor(Date.now() / 1000);
  const input = `${encodeJson({ alg: "RS256", kid })}.${encodeJson({
    iss: "https://appleid.apple.com",
    aud: BUNDLE,
    iat: now,
    exp: now + 600,
    sub: "001234.abcdef.1234",
    ...claims,
  })}`;
  const signature = new Uint8Array(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", keys.privateKey, textEncoder.encode(input)));
  return `${input}.${toBase64Url(signature)}`;
}

/** Stands in for Apple: its keys, token exchange and revocation. */
function stubApple({ exchange = 200, revoke = 200 } = {}) {
  const calls = [];
  const fetchMock = vi.fn(async (url, init) => {
    calls.push({ url: String(url), body: init?.body ? Object.fromEntries(new URLSearchParams(init.body)) : null });
    if (String(url) === "https://appleid.apple.com/auth/keys") {
      const jwk = await crypto.subtle.exportKey("jwk", appleKeys.publicKey);
      return new Response(JSON.stringify({ keys: [{ kty: "RSA", kid: "test-kid", use: "sig", alg: "RS256", n: jwk.n, e: jwk.e }] }));
    }
    if (String(url) === "https://appleid.apple.com/auth/token") {
      return new Response(JSON.stringify({ refresh_token: "apple-refresh-1", access_token: "a", id_token: "x" }), { status: exchange });
    }
    if (String(url) === "https://appleid.apple.com/auth/revoke") return new Response("", { status: revoke });
    return new Response("not found", { status: 404 });
  });
  vi.stubGlobal("fetch", fetchMock);
  return calls;
}

beforeEach(() => resetAppleKeyCache());
afterEach(() => vi.unstubAllGlobals());

function appEnv(overrides = {}) {
  return testEnv({ ALLOW_DEV_SESSIONS: "true", ACCOUNTS: new SqliteDatabase(), ...overrides });
}

/** One phone talking to the API. */
function device(env, name) {
  let token;
  const request = async (method, path, body) => {
    const headers = { "Content-Type": "application/json" };
    if (token) headers.Authorization = `Bearer ${token}`;
    const response = await handleRequest(
      new Request(`https://api.test${path}`, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) }),
      env,
    );
    return { status: response.status, body: await response.json() };
  };
  return {
    env,
    request,
    get token() {
      return token;
    },
    set token(value) {
      token = value;
    },
    async session() {
      const { body } = await request("POST", "/v1/dev-session", { device: name });
      token = body.token;
      return verifySessionToken(env.TOKEN_SECRET, token);
    },
    async signIn(claims = {}, extra = {}) {
      const { body: c } = await request("POST", "/v1/challenge");
      const result = await request("POST", "/v1/auth/apple", {
        identityToken: await identityToken({ nonce: await nonceFor(c.challenge), ...claims }),
        challenge: c.challenge,
        ...extra,
      });
      if (result.status === 200) token = result.body.token;
      return result;
    },
  };
}

const bookId = "6F9619FF-8B86-D011-B42D-00C04FC964FF";
const otherBookId = "0E984725-C51C-4BF4-9960-E1C80E27ABA0";
const storedBook = (id, title) => ({
  id,
  title,
  language: "english",
  createdAt: "2026-11-20T08:00:00Z",
  pages: [{ number: 1, text: "Test page words for the shelf.", status: { ready: {} }, cues: [] }],
});

describe("identity tokens", () => {
  it("accepts Apple's token for this app with our nonce, and nothing else", async () => {
    stubApple();
    const nonce = await nonceFor("challenge-1");
    const ok = await verifyIdentityToken(await identityToken({ nonce }), { audience: BUNDLE, nonce });
    expect(ok.sub).toBe("001234.abcdef.1234");

    const reject = async (token, expected = { audience: BUNDLE, nonce }) =>
      expect(verifyIdentityToken(await token, expected)).rejects.toThrow();
    await reject(identityToken({ nonce, aud: "com.other.app" }));
    await reject(identityToken({ nonce, iss: "https://evil.example" }));
    await reject(identityToken({ nonce, exp: Math.floor(Date.now() / 1000) - 3600 }));
    await reject(identityToken({ nonce: await nonceFor("another challenge") }));
    await reject(identityToken({ nonce }, { kid: "unknown-kid" }));
    await reject(identityToken({ nonce }, { keys: forgerKeys }));
    await reject(Promise.resolve("not.a.token"));
  });

  it("signs the client secret with the .p8 key, as Apple expects", async () => {
    const secret = await clientSecret({ privateKey: p8.pem, keyId: "KEY123", teamId: "TEAM123456", clientId: BUNDLE });
    const [header, claims, signature] = secret.split(".");
    expect(JSON.parse(new TextDecoder().decode(fromBase64(header)))).toEqual({ alg: "ES256", kid: "KEY123" });
    const body = JSON.parse(new TextDecoder().decode(fromBase64(claims)));
    expect(body).toMatchObject({ iss: "TEAM123456", sub: BUNDLE, aud: "https://appleid.apple.com" });
    expect(body.exp - body.iat).toBeLessThanOrEqual(15777000);
    const valid = await crypto.subtle.verify(
      { name: "ECDSA", hash: "SHA-256" },
      p8.publicKey,
      fromBase64(signature),
      textEncoder.encode(`${header}.${claims}`),
    );
    expect(valid).toBe(true);
  });

  it("keeps refresh tokens sealed", async () => {
    const sealed = await sealToken("secret", "apple-refresh-1");
    expect(sealed).not.toContain("apple-refresh");
    expect(await openToken("secret", sealed)).toBe("apple-refresh-1");
    expect(await openToken("another secret", sealed)).toBeNull();
  });
});

describe("signing in", () => {
  it("creates one account per Apple ID, links each device, and puts it in their sessions", async () => {
    stubApple();
    const env = appEnv();
    const phone = device(env, "phone-device-1");
    expect((await phone.session()).acct).toBeUndefined();

    const first = await phone.signIn();
    expect(first.status).toBe(200);
    expect(first.body.created).toBe(true);
    expect(first.body.account.shelves).toEqual([{ id: expect.stringMatching(/^shelf_/), kind: "personal", role: "owner", name: null }]);
    expect((await verifySessionToken(env.TOKEN_SECRET, first.body.token)).acct).toBe(first.body.account.id);

    // A new session for the same device still carries the account.
    expect((await phone.session()).acct).toBe(first.body.account.id);

    const ipad = device(env, "ipad-device-2");
    await ipad.session();
    const second = await ipad.signIn();
    expect(second.body.created).toBe(false);
    expect(second.body.account.id).toBe(first.body.account.id);

    const stranger = device(env, "other-device-3");
    await stranger.session();
    const other = await stranger.signIn({ sub: "009999.other.0001" });
    expect(other.body.account.id).not.toBe(first.body.account.id);

    // Apple's user ID isn't stored as is; no email or name at all.
    const accounts = JSON.stringify(env.ACCOUNTS.rows("accounts"));
    expect(accounts).not.toContain("001234.abcdef.1234");
    expect(env.ACCOUNTS.rows("accounts")).toHaveLength(2);
  });

  it("links an App Attest device, and the next assertion's session carries the account", async () => {
    stubApple();
    const authority = await createAuthority();
    const env = appEnv({ ALLOW_DEV_SESSIONS: "false" });
    const call = async (path, body, token) => {
      const response = await handleRequest(
        new Request(`https://api.test${path}`, {
          method: "POST",
          headers: { "Content-Type": "application/json", ...(token ? { Authorization: `Bearer ${token}` } : {}) },
          body: JSON.stringify(body ?? {}),
        }),
        env,
        { rootCertificate: authority.rootDer },
      );
      return response.json();
    };
    const key = await createDeviceKey();
    let challenge = (await call("/v1/challenge")).challenge;
    const attestation = await createAttestation({ authority, device: key, clientDataHash: await sha256(textEncoder.encode(challenge)) });
    const { token } = await call("/v1/attest", { keyId: key.keyId, attestation: toBase64(attestation), challenge });
    challenge = (await call("/v1/challenge")).challenge;
    const signedIn = await call(
      "/v1/auth/apple",
      { identityToken: await identityToken({ nonce: await nonceFor(challenge) }), challenge },
      token,
    );
    expect(signedIn.account.id).toMatch(/^acct_/);

    challenge = (await call("/v1/challenge")).challenge;
    const assertion = await createAssertion({ device: key, clientDataHash: await sha256(textEncoder.encode(challenge)), counter: 1 });
    const refreshed = await call("/v1/assert", { keyId: key.keyId, assertion: toBase64(assertion), challenge });
    expect((await verifySessionToken(env.TOKEN_SECRET, refreshed.token)).acct).toBe(signedIn.account.id);
  });

  it("rejects replayed challenges' tokens, other apps' tokens and devices without a session", async () => {
    stubApple();
    const env = appEnv();
    const phone = device(env, "phone-device-1");
    expect((await phone.request("POST", "/v1/auth/apple", {})).status).toBe(401);
    await phone.session();
    expect((await phone.signIn({ nonce: "0".repeat(64) })).status).toBe(401);
    expect((await phone.signIn({ aud: "com.other.app" })).status).toBe(401);
    expect((await phone.request("POST", "/v1/auth/apple", { identityToken: "x", challenge: "1.2.3" })).status).toBe(401);
    expect((await phone.request("GET", "/v1/account")).body.code).toBe("signed_out");
  });

  it("keeps a sealed refresh token when the .p8 key is set, and skips the exchange without it", async () => {
    const calls = stubApple();
    const env = appEnv({ APPLE_SIGNIN_KEY: p8.pem, APPLE_SIGNIN_KEY_ID: "KEY123" });
    const phone = device(env, "phone-device-1");
    await phone.session();
    await phone.signIn({}, { authorizationCode: "code-1" });
    const exchange = calls.find((c) => c.url.endsWith("/auth/token"));
    expect(exchange.body).toMatchObject({ client_id: BUNDLE, code: "code-1", grant_type: "authorization_code" });
    const [row] = env.ACCOUNTS.rows("accounts");
    expect(row.apple_refresh).toBeTruthy();
    expect(row.apple_refresh).not.toContain("apple-refresh-1");

    const plain = appEnv();
    const calls2 = stubApple();
    const other = device(plain, "phone-device-2");
    await other.session();
    expect((await other.signIn({}, { authorizationCode: "code-2" })).status).toBe(200);
    expect(calls2.some((c) => c.url.endsWith("/auth/token"))).toBe(false);
    expect(plain.ACCOUNTS.rows("accounts")[0].apple_refresh).toBeNull();
  });

  it("signs a device out at once, without touching its other devices", async () => {
    stubApple();
    const env = appEnv();
    const phone = device(env, "phone-device-1");
    await phone.session();
    await phone.signIn();
    const ipad = device(env, "ipad-device-2");
    await ipad.session();
    await ipad.signIn();
    const stale = phone.token;

    const out = await phone.request("POST", "/v1/auth/signout");
    expect(out.status).toBe(200);
    expect((await verifySessionToken(env.TOKEN_SECRET, out.body.token)).acct).toBeUndefined();
    phone.token = stale; // still within the hour
    expect((await phone.request("GET", "/v1/account")).body.code).toBe("signed_out");
    expect((await ipad.request("GET", "/v1/account")).status).toBe(200);
  });

  it("works as before when no accounts database is configured", async () => {
    const env = testEnv({ ALLOW_DEV_SESSIONS: "true" });
    const { token } = await (await handleRequest(new Request("https://api.test/v1/dev-session", { method: "POST" }), env)).json();
    expect(token).toBeTruthy();
    const response = await handleRequest(
      new Request("https://api.test/v1/account", { headers: { Authorization: `Bearer ${token}` } }),
      env,
    );
    expect(response.status).toBe(503);
  });
});

describe("the cloud shelf", () => {
  async function signedInPair() {
    stubApple();
    const env = appEnv();
    const phone = device(env, "phone-device-1");
    await phone.session();
    const { body } = await phone.signIn();
    const ipad = device(env, "ipad-device-2");
    await ipad.session();
    await ipad.signIn();
    return { env, phone, ipad, shelf: body.account.shelves[0].id };
  }

  it("restores a book saved on one device on another, cover and all", async () => {
    const { phone, ipad, shelf } = await signedInPair();
    const put = await phone.request("PUT", `/v1/shelves/${shelf}/books/${bookId.toLowerCase()}`, {
      modifiedAt: "2026-11-20T08:00:00.000Z",
      book: storedBook(bookId, "Test Book"),
      cover: "/9j/4AAQSkZJRg==",
    });
    expect(put.status).toBe(200);
    expect(put.body.result).toBe("saved");

    const list = await ipad.request("GET", `/v1/shelves/${shelf}/books`);
    expect(list.body.books).toEqual([{ id: bookId, modifiedAt: "2026-11-20T08:00:00.000Z", deleted: false }]);
    const got = await ipad.request("GET", `/v1/shelves/${shelf}/books/${bookId}`);
    expect(got.body.book.title).toBe("Test Book");
    expect(got.body.book.pages[0].text).toBe("Test page words for the shelf.");
    expect(got.body.cover).toBe("/9j/4AAQSkZJRg==");
  });

  it("keeps the latest edit, and a deletion reaches other devices without the book's content", async () => {
    const { env, phone, ipad, shelf } = await signedInPair();
    const path = `/v1/shelves/${shelf}/books/${bookId}`;
    await phone.request("PUT", path, { modifiedAt: "2026-11-21T08:00:00.000Z", book: storedBook(bookId, "Renamed") });
    const older = await ipad.request("PUT", path, { modifiedAt: "2026-11-20T08:00:00.000Z", book: storedBook(bookId, "Old") });
    expect(older.body.result).toBe("older");
    expect((await ipad.request("GET", path)).body.book.title).toBe("Renamed");

    // A phone clock far ahead can't win every later edit.
    const future = await ipad.request("PUT", path, { modifiedAt: "2099-01-01T00:00:00.000Z", book: storedBook(bookId, "Future") });
    expect(Date.parse(future.body.modifiedAt)).toBeLessThanOrEqual(Date.now());

    const removed = await phone.request("DELETE", `${path}?modifiedAt=${new Date().toISOString()}`);
    expect(removed.body.result).toBe("saved");
    const entry = (await ipad.request("GET", `/v1/shelves/${shelf}/books`)).body.books[0];
    expect(entry.deleted).toBe(true);
    const row = env.ACCOUNTS.rows("shelf_books")[0];
    expect(row.data).toBeNull();
    expect(row.cover).toBeNull();
  });

  it("is private to the account", async () => {
    const { env, phone, shelf } = await signedInPair();
    await phone.request("PUT", `/v1/shelves/${shelf}/books/${bookId}`, { modifiedAt: "2026-11-20T08:00:00.000Z", book: storedBook(bookId, "Mine") });

    const stranger = device(env, "other-device-3");
    await stranger.session();
    expect((await stranger.request("GET", `/v1/shelves/${shelf}/books`)).body.code).toBe("signed_out");
    await stranger.signIn({ sub: "009999.other.0001" });
    expect((await stranger.request("GET", `/v1/shelves/${shelf}/books`)).status).toBe(404);
    expect((await stranger.request("GET", `/v1/shelves/${shelf}/books/${bookId}`)).status).toBe(404);
    expect((await stranger.request("PUT", `/v1/shelves/${shelf}/books/${bookId}`, { modifiedAt: "2026-11-22T08:00:00.000Z", book: storedBook(bookId, "Theirs") })).status).toBe(404);
  });

  it("rejects malformed books", async () => {
    const { phone, shelf } = await signedInPair();
    const path = `/v1/shelves/${shelf}/books/${bookId}`;
    expect((await phone.request("PUT", path, { modifiedAt: "2026-11-20T08:00:00Z" })).status).toBe(400);
    expect((await phone.request("PUT", path, { modifiedAt: "yesterday", book: storedBook(bookId, "x") })).status).toBe(400);
    expect((await phone.request("PUT", path, { modifiedAt: "2026-11-20T08:00:00Z", book: storedBook(otherBookId, "x") })).status).toBe(400);
    expect((await phone.request("PUT", path, { modifiedAt: "2026-11-20T08:00:00Z", book: storedBook(bookId, "x"), cover: "<script>" })).status).toBe(400);
    const huge = storedBook(bookId, "x");
    huge.pages[0].text = "w".repeat(300 * 1024);
    expect([413, 400]).toContain((await phone.request("PUT", path, { modifiedAt: "2026-11-20T08:00:00Z", book: huge })).status);
    expect((await phone.request("GET", `/v1/shelves/${shelf}/books/not-a-uuid`)).status).toBe(404);
  });

  it("keeps book text out of the shared plans", async () => {
    const { env, phone, shelf } = await signedInPair();
    const books = new SqliteDatabase();
    env.BOOKS = books;
    await phone.request("PUT", `/v1/shelves/${shelf}/books/${bookId}`, { modifiedAt: "2026-11-20T08:00:00Z", book: storedBook(bookId, "Mine") });
    expect(books.db.prepare("SELECT name FROM sqlite_master WHERE type = 'table'").all()).toEqual([]);
  });
});

describe("shelf size", () => {
  it("refuses a book that would take the shelf past its size, and still takes smaller edits", async () => {
    const db = new SqliteDatabase();
    const put = (id, words, at, cover = null) =>
      putShelfBook(db, "shelf_x", id, { modifiedAt: at, book: { words }, cover, by: "acct" }, new Date(), 1000);
    expect(await put("b1", "x".repeat(600), "2026-12-01T00:00:01Z")).toBe("saved");
    expect(await put("b2", "y".repeat(300), "2026-12-01T00:00:02Z")).toBe("saved");
    // Over 1000 bytes with the others: refused.
    expect(await put("b3", "z".repeat(200), "2026-12-01T00:00:03Z")).toBe("full");
    expect(await put("b2", "y".repeat(300), "2026-12-01T00:00:04Z", "A".repeat(200))).toBe("full");
    // The same book made smaller fits; a deleted book frees its room.
    expect(await put("b1", "x".repeat(100), "2026-12-01T00:00:05Z")).toBe("saved");
    expect(await put("b3", "z".repeat(200), "2026-12-01T00:00:06Z")).toBe("saved");
    expect(await putShelfBook(db, "shelf_x", "b2", { modifiedAt: "2026-12-01T00:00:07Z", book: null, cover: null, by: "acct" }, new Date(), 1000)).toBe("saved");
    expect(await put("b4", "w".repeat(400), "2026-12-01T00:00:08Z")).toBe("saved");
  });
});

describe("deleting the account", () => {
  async function signedInWithBook(envOverrides = {}) {
    const calls = stubApple();
    const env = appEnv(envOverrides);
    const phone = device(env, "phone-device-1");
    await phone.session();
    const { body } = await phone.signIn({}, { authorizationCode: "code-1" });
    const ipad = device(env, "ipad-device-2");
    await ipad.session();
    await ipad.signIn();
    const shelf = body.account.shelves[0].id;
    await phone.request("PUT", `/v1/shelves/${shelf}/books/${bookId}`, { modifiedAt: "2026-11-20T08:00:00Z", book: storedBook(bookId, "Mine"), cover: "/9j/" });
    // Someone else's account stays.
    const stranger = device(env, "other-device-3");
    await stranger.session();
    await stranger.signIn({ sub: "009999.other.0001" });
    return { env, phone, ipad, stranger, shelf, calls };
  }

  it("removes the account and all its data, signs out its devices and revokes Apple access", async () => {
    const { env, phone, ipad, stranger, shelf, calls } = await signedInWithBook({ APPLE_SIGNIN_KEY: p8.pem, APPLE_SIGNIN_KEY_ID: "KEY123" });
    const result = await phone.request("DELETE", "/v1/account");
    expect(result.status).toBe(200);
    expect(result.body).toMatchObject({ deleted: true, appleAccess: "revoked" });
    expect((await verifySessionToken(env.TOKEN_SECRET, result.body.token)).acct).toBeUndefined();
    const revoke = calls.find((c) => c.url.endsWith("/auth/revoke"));
    expect(revoke.body).toMatchObject({ client_id: BUNDLE, token: "apple-refresh-1", token_type_hint: "refresh_token" });

    expect(env.ACCOUNTS.rows("accounts")).toHaveLength(1);
    expect(env.ACCOUNTS.rows("shelf_books")).toEqual([]);
    expect(env.ACCOUNTS.rows("shelves")).toHaveLength(1);
    expect(env.ACCOUNTS.rows("shelf_members")).toHaveLength(1);
    expect(env.ACCOUNTS.rows("account_devices")).toHaveLength(1);
    expect((await ipad.request("GET", `/v1/shelves/${shelf}/books`)).body.code).toBe("signed_out");
    expect((await stranger.request("GET", "/v1/account")).status).toBe(200);

    // Signing in again with the same Apple ID starts a new, empty account.
    await phone.session();
    const again = await phone.signIn();
    expect(again.body.created).toBe(true);
  });

  it("still deletes everything when the .p8 key isn't configured, and says the revoke was skipped", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const { env, phone, calls } = await signedInWithBook();
    const result = await phone.request("DELETE", "/v1/account");
    expect(result.body).toMatchObject({ deleted: true, appleAccess: "skipped" });
    expect(calls.some((c) => c.url.endsWith("/auth/revoke"))).toBe(false);
    expect(env.ACCOUNTS.rows("shelf_books")).toEqual([]);
    expect(warn.mock.calls.some(([message]) => String(message).includes("revoke skipped"))).toBe(true);
    warn.mockRestore();
  });

  it("deletes the phone's readings still waiting for improvement, and keeps improved plans and others' readings", async () => {
    const improve = new SqliteDatabase();
    const { phone } = await signedInWithBook({ IMPROVE: improve });
    const phoneOwner = await improveOwnerOf((await verifySessionToken(phone.env.TOKEN_SECRET, phone.token)).sub);
    await forgetUploads(improve, phoneOwner); // creates the tables
    const add = (id, owner, status, upload) => {
      improve.db.prepare("INSERT INTO improve_books (id, owner, book_id, language, created_at) VALUES (?, ?, ?, 'en', '2026-11-30')").run(id, owner, `BOOK-${id}`);
      improve.db
        .prepare("INSERT INTO improve_jobs (book, reason, status, upload, share, month, created_at) VALUES (?, 'feedback', ?, ?, 0, '2026-11', '2026-11-30')")
        .run(id, status, upload);
    };
    add(1, phoneOwner, "queued", "{\"readings\":[]}");
    add(2, phoneOwner, "done", null);
    add(3, "someone-else", "queued", "{\"readings\":[]}");

    expect((await phone.request("DELETE", "/v1/account")).body).toMatchObject({ deleted: true });
    const jobs = improve.rows("improve_jobs").map(({ book, status, upload }) => ({ book, status, upload }));
    expect(jobs).toEqual([
      { book: 1, status: "deleted", upload: null },
      { book: 2, status: "done", upload: null },
      { book: 3, status: "queued", upload: "{\"readings\":[]}" },
    ]);
  });

  it("deletes the data even if Apple's revoke fails", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const { env, phone } = await signedInWithBook({ APPLE_SIGNIN_KEY: p8.pem, APPLE_SIGNIN_KEY_ID: "KEY123" });
    stubApple({ revoke: 400 });
    const result = await phone.request("DELETE", "/v1/account");
    expect(result.body).toMatchObject({ deleted: true, appleAccess: "failed" });
    expect(env.ACCOUNTS.rows("shelf_books")).toEqual([]);
    warn.mockRestore();
  });
});
