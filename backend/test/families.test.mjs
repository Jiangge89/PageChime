// Families (stage G): invites, the shared shelf, leaving, removing and
// deleting accounts. Plain JS so it can use node:sqlite, like accounts.test.mjs.
import { DatabaseSync } from "node:sqlite";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { handleRequest } from "../src/index";
import { nonceFor, resetAppleKeyCache } from "../src/appleAuth";
import { newInviteCode, normalizeInviteCode, cleanName } from "../src/families";
import { textEncoder, toBase64Url } from "../src/encoding";
import { nextMonth } from "../src/plans";
import { CountingLimiter, testEnv } from "./helpers";
import { createStoreAuthority, signTransaction, transactionPayload } from "./storeHelpers";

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

let storeAuthority;

beforeAll(async () => {
  storeAuthority = await createStoreAuthority();
  appleKeys = await crypto.subtle.generateKey(
    { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true,
    ["sign", "verify"],
  );
});

const encodeJson = (value) => toBase64Url(textEncoder.encode(JSON.stringify(value)));

async function identityToken(claims) {
  const now = Math.floor(Date.now() / 1000);
  const input = `${encodeJson({ alg: "RS256", kid: "test-kid" })}.${encodeJson({
    iss: "https://appleid.apple.com",
    aud: BUNDLE,
    iat: now,
    exp: now + 600,
    ...claims,
  })}`;
  const signature = new Uint8Array(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", appleKeys.privateKey, textEncoder.encode(input)));
  return `${input}.${toBase64Url(signature)}`;
}

function stubApple() {
  vi.stubGlobal(
    "fetch",
    vi.fn(async (url) => {
      if (String(url) === "https://appleid.apple.com/auth/keys") {
        const jwk = await crypto.subtle.exportKey("jwk", appleKeys.publicKey);
        return new Response(JSON.stringify({ keys: [{ kty: "RSA", kid: "test-kid", use: "sig", alg: "RS256", n: jwk.n, e: jwk.e }] }));
      }
      return new Response("", { status: 200 });
    }),
  );
}

beforeEach(() => {
  resetAppleKeyCache();
  stubApple();
});
afterEach(() => vi.unstubAllGlobals());

function appEnv(overrides = {}) {
  return testEnv({ ALLOW_DEV_SESSIONS: "true", ACCOUNTS: new SqliteDatabase(), ...overrides });
}

/** A phone of the Apple ID `appleSub`, signed in. */
async function parent(env, deviceName, appleSub) {
  let token;
  const request = async (method, path, body) => {
    const headers = { "Content-Type": "application/json" };
    if (token) headers.Authorization = `Bearer ${token}`;
    const response = await handleRequest(
      new Request(`https://api.test${path}`, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) }),
      env,
      { appStoreRoot: storeAuthority.rootDer, deviceCheck: null },
    );
    const text = await response.text();
    let parsed;
    try {
      parsed = JSON.parse(text);
    } catch {
      parsed = text;
    }
    return { status: response.status, body: parsed, headers: response.headers };
  };
  token = (await request("POST", "/v1/dev-session", { device: deviceName })).body.token;
  const phone = {
    request,
    async signIn() {
      const { body: c } = await request("POST", "/v1/challenge");
      const result = await request("POST", "/v1/auth/apple", {
        identityToken: await identityToken({ sub: appleSub, nonce: await nonceFor(c.challenge) }),
        challenge: c.challenge,
      });
      expect(result.status).toBe(200);
      token = result.body.token;
      phone.account = result.body.account;
      phone.personalShelf = result.body.account.shelves.find((s) => s.kind === "personal").id;
      return result;
    },
    family: async () => (await request("GET", "/v1/family")).body.family,
  };
  return phone;
}

async function signedIn(env, deviceName, appleSub) {
  const phone = await parent(env, deviceName, appleSub);
  await phone.signIn();
  return phone;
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

/** Mum creates a family and invites Dad, who joins. */
async function familyOfTwo(env = appEnv()) {
  const mum = await signedIn(env, "mum-phone-0001", "001111.mum.0001");
  const dad = await signedIn(env, "dad-phone-0002", "002222.dad.0002");
  const created = await mum.request("POST", "/v1/family", { name: "Mum" });
  expect(created.status).toBe(200);
  const invite = await mum.request("POST", "/v1/family/invites");
  expect(invite.status).toBe(200);
  const joined = await dad.request("POST", "/v1/family/join", { code: invite.body.code });
  expect(joined.status).toBe(200);
  return { env, mum, dad, shelf: created.body.family.id, invite: invite.body };
}

describe("invite codes", () => {
  it("are 8 easy-to-read characters, typed in any case with or without the dash", () => {
    const codes = new Set(Array.from({ length: 200 }, () => newInviteCode()));
    expect(codes.size).toBe(200);
    for (const code of codes) expect(code).toMatch(/^[ABCDEFGHJKMNPQRSTUVWXYZ2-9]{8}$/);
    expect(normalizeInviteCode("k7mx-4qpa")).toBe("K7MX4QPA");
    expect(normalizeInviteCode(" K7MX 4QPA ")).toBe("K7MX4QPA");
    expect(normalizeInviteCode("K7MX-4QP0")).toBeNull(); // no zeros
    expect(normalizeInviteCode("K7MX4QP")).toBeNull();
    expect(normalizeInviteCode(42)).toBeNull();
  });

  it("names are one short line, or nothing", () => {
    expect(cleanName("  Jack\n Wu ")).toBe("Jack Wu");
    expect(cleanName("   ")).toBeNull();
    expect(cleanName(null)).toBeNull();
    expect(Array.from(cleanName("长".repeat(100)))).toHaveLength(40);
  });
});

describe("making a family", () => {
  it("creates a family owned by its creator, with one family per account", async () => {
    const env = appEnv();
    const mum = await signedIn(env, "mum-phone-0001", "001111.mum.0001");
    expect(await mum.family()).toBeNull();

    const created = await mum.request("POST", "/v1/family", { name: "Mum" });
    expect(created.body.family).toMatchObject({
      id: expect.stringMatching(/^shelf_[A-Za-z0-9_-]{16}$/),
      role: "owner",
      members: [{ id: expect.stringMatching(/^mbr_/), name: "Mum", number: 1, role: "owner", you: true }],
      openInvites: 0,
      limit: 6,
    });
    // The family's shelf is listed with the account, next to the personal one.
    const account = (await mum.request("GET", "/v1/account")).body.account;
    expect(account.shelves.map((s) => s.kind)).toEqual(["personal", "family"]);

    const again = await mum.request("POST", "/v1/family", {});
    expect(again.status).toBe(409);
    expect(again.body.code).toBe("already_in_family");
  });

  it("needs a signed-in account", async () => {
    const env = appEnv();
    const visitor = await parent(env, "visitor-0003", "003333.v.0003");
    expect((await visitor.request("POST", "/v1/family", {})).body.code).toBe("signed_out");
    expect((await visitor.request("GET", "/v1/family")).body.code).toBe("signed_out");
  });

  it("points invite links at the site when one is configured, and ignores an address that isn't https", async () => {
    for (const [base, expected] of [
      ["https://pagechime.cliffdao.com/", "https://pagechime.cliffdao.com"],
      ["http://pagechime.cliffdao.com", "https://api.test"],
      ["not a url", "https://api.test"],
    ]) {
      const env = appEnv({ INVITE_LINK_BASE: base });
      const mum = await signedIn(env, "mum-phone-0001", "001111.mum.0001");
      await mum.request("POST", "/v1/family", { name: "Mum" });
      const invite = (await mum.request("POST", "/v1/family/invites")).body;
      expect(invite.link).toBe(`${expected}/join/${invite.code}`);
    }
  });

  it("an invite brings in another adult, once, and shows who invited them first", async () => {
    const env = appEnv();
    const mum = await signedIn(env, "mum-phone-0001", "001111.mum.0001");
    await mum.request("POST", "/v1/family", { name: "Mum" });
    const invite = (await mum.request("POST", "/v1/family/invites")).body;
    expect(invite.code).toMatch(/^[A-Z2-9]{4}-[A-Z2-9]{4}$/);
    expect(invite.link).toBe(`https://api.test/join/${invite.code}`);
    expect(Date.parse(invite.expiresAt) - Date.now()).toBeGreaterThan(6.9 * 24 * 3600 * 1000);
    expect((await mum.family()).openInvites).toBe(1);
    // Only a hash of the code is kept.
    expect(JSON.stringify(env.ACCOUNTS.rows("family_invites"))).not.toContain(invite.code.replace("-", ""));

    // Before signing in, the invitee sees who invited them.
    const dad = await parent(env, "dad-phone-0002", "002222.dad.0002");
    const preview = await dad.request("GET", `/v1/family/invites/${invite.code.toLowerCase()}`);
    expect(preview.body).toMatchObject({ inviter: "Mum", members: 1 });
    // Joining needs Sign in with Apple.
    expect((await dad.request("POST", "/v1/family/join", { code: invite.code })).body.code).toBe("signed_out");

    await dad.signIn();
    const joined = await dad.request("POST", "/v1/family/join", { code: invite.code });
    expect(joined.status).toBe(200);
    expect(joined.body.family.role).toBe("member");
    expect(joined.body.family.members.map(({ name, number, role, you }) => ({ name, number, role, you }))).toEqual([
      { name: "Mum", number: 1, role: "owner", you: false },
      { name: null, number: 2, role: "member", you: true },
    ]);
    // Account IDs never reach the other members.
    expect(JSON.stringify(joined.body)).not.toContain(mum.account.id);

    // Used up.
    const gran = await signedIn(env, "gran-phone-0004", "004444.gran.0004");
    const reused = await gran.request("POST", "/v1/family/join", { code: invite.code });
    expect(reused.status).toBe(404);
    expect(reused.body.code).toBe("invite_invalid");
    expect((await gran.request("GET", `/v1/family/invites/${invite.code}`)).body.code).toBe("invite_invalid");
    expect((await mum.family()).openInvites).toBe(0);
  });

  it("rejects expired and made-up codes, and someone already in another family", async () => {
    const { env, mum } = await familyOfTwo();
    const gran = await signedIn(env, "gran-phone-0004", "004444.gran.0004");
    expect((await gran.request("POST", "/v1/family/join", { code: "ABCD-EFGH" })).body.code).toBe("invite_invalid");
    expect((await gran.request("POST", "/v1/family/join", { code: "not a code" })).body.code).toBe("invite_invalid");

    const expiring = (await mum.request("POST", "/v1/family/invites")).body;
    env.ACCOUNTS.db.prepare("UPDATE family_invites SET expires_at = '2020-01-01T00:00:00.000Z'").run();
    expect((await gran.request("POST", "/v1/family/join", { code: expiring.code })).body.code).toBe("invite_invalid");

    // Gran has her own family: she must leave it before joining another.
    await gran.request("POST", "/v1/family", {});
    const fresh = (await mum.request("POST", "/v1/family/invites")).body;
    const blocked = await gran.request("POST", "/v1/family/join", { code: fresh.code });
    expect(blocked.status).toBe(409);
    expect(blocked.body.code).toBe("already_in_family");
  });

  it("stops at the family size, and at five open invites", async () => {
    const env = appEnv({ FAMILY_MAX_MEMBERS: "3" });
    const { mum } = await familyOfTwo(env);
    const first = (await mum.request("POST", "/v1/family/invites")).body;
    const second = (await mum.request("POST", "/v1/family/invites")).body;
    const gran = await signedIn(env, "gran-phone-0004", "004444.gran.0004");
    expect((await gran.request("POST", "/v1/family/join", { code: first.code })).status).toBe(200);
    expect((await mum.family()).limit).toBe(3);

    const full = await mum.request("POST", "/v1/family/invites");
    expect(full.status).toBe(409);
    expect(full.body.code).toBe("family_full");
    const grandpa = await signedIn(env, "grandpa-0005", "005555.gp.0005");
    expect((await grandpa.request("POST", "/v1/family/join", { code: second.code })).body.code).toBe("family_full");

    const roomy = await familyOfTwo(appEnv());
    for (let i = 0; i < 5; i++) expect((await roomy.mum.request("POST", "/v1/family/invites")).status).toBe(200);
    expect((await roomy.mum.request("POST", "/v1/family/invites")).body.code).toBe("too_many_invites");
    expect((await roomy.mum.request("DELETE", "/v1/family/invites")).body.cancelled).toBe(5);
    expect((await roomy.mum.family()).openInvites).toBe(0);
  });

  it("limits how fast codes can be tried", async () => {
    const env = appEnv({ AUTH_LIMITER: new CountingLimiter(8) });
    const dad = await signedIn(env, "dad-phone-0002", "002222.dad.0002");
    let limited = false;
    for (let i = 0; i < 10 && !limited; i++) {
      limited = (await dad.request("POST", "/v1/family/join", { code: "ABCD-EFGH" })).status === 429;
    }
    expect(limited).toBe(true);
  });

  it("serves a page for the invite link that opens the app", async () => {
    const { dad, invite } = await familyOfTwo();
    const page = await dad.request("GET", `/join/${invite.code}`);
    expect(page.status).toBe(200);
    expect(page.headers.get("Content-Type")).toContain("text/html");
    expect(page.body).toContain(`pagechime://join/${invite.code}`);
    expect(page.body).toContain(invite.code);
    const bad = await dad.request("GET", "/join/%3Cscript%3E");
    expect(bad.status).toBe(404);
    expect(bad.body).not.toContain("<script>");
  });
});

describe("the family's shelf", () => {
  it("books one member adds appear for the others, and a deletion reaches everyone", async () => {
    const { env, mum, dad, shelf } = await familyOfTwo();
    const put = await mum.request("PUT", `/v1/shelves/${shelf}/books/${bookId}`, {
      modifiedAt: "2026-11-29T08:00:00Z",
      book: storedBook(bookId, "Photographed by Mum"),
      cover: "/9j/",
    });
    expect(put.body.result).toBe("saved");
    await dad.request("PUT", `/v1/shelves/${shelf}/books/${otherBookId}`, {
      modifiedAt: "2026-11-29T09:00:00Z",
      book: storedBook(otherBookId, "Photographed by Dad"),
    });

    const listed = (await dad.request("GET", `/v1/shelves/${shelf}/books`)).body.books;
    expect(listed.map((b) => b.id).sort()).toEqual([otherBookId, bookId].sort());
    expect((await dad.request("GET", `/v1/shelves/${shelf}/books/${bookId}`)).body.book.title).toBe("Photographed by Mum");

    // Dad deletes Mum's book: a tombstone, like on a personal shelf.
    await dad.request("DELETE", `/v1/shelves/${shelf}/books/${bookId}?modifiedAt=2026-11-29T10:00:00Z`);
    const after = (await mum.request("GET", `/v1/shelves/${shelf}/books`)).body.books;
    expect(after.find((b) => b.id === bookId)).toMatchObject({ deleted: true });
    expect((await mum.request("GET", `/v1/shelves/${shelf}/books/${bookId}`)).body).toMatchObject({ deleted: true, book: null });

    // Someone outside the family can't see it.
    const stranger = await signedIn(env, "stranger-0009", "009999.s.0009");
    expect((await stranger.request("GET", `/v1/shelves/${shelf}/books`)).status).toBe(404);
  });

  it("members can show or hide their name", async () => {
    const { mum, dad } = await familyOfTwo();
    await dad.request("POST", "/v1/family/name", { name: "Dad" });
    expect((await mum.family()).members.map((m) => m.name)).toEqual(["Mum", "Dad"]);
    await mum.request("POST", "/v1/family/name", { name: null });
    expect((await dad.family()).members.map((m) => m.name)).toEqual([null, "Dad"]);
    expect((await dad.request("POST", "/v1/family/name", {})).status).toBe(400);
  });
});

describe("leaving and removing", () => {
  it("a member leaves; the family and its books stay", async () => {
    const { env, mum, dad, shelf } = await familyOfTwo();
    await mum.request("PUT", `/v1/shelves/${shelf}/books/${bookId}`, { modifiedAt: "2026-11-29T08:00:00Z", book: storedBook(bookId, "Ours") });
    const left = await dad.request("POST", "/v1/family/leave");
    expect(left.body).toEqual({ outcome: "left", family: null });
    expect(await dad.family()).toBeNull();
    expect((await dad.request("GET", `/v1/shelves/${shelf}/books`)).status).toBe(404);
    expect((await mum.family()).members).toHaveLength(1);
    expect((await mum.request("GET", `/v1/shelves/${shelf}/books`)).body.books).toHaveLength(1);
    // Dad's personal shelf is still his.
    expect((await dad.request("GET", `/v1/shelves/${dad.personalShelf}/books`)).status).toBe(200);
    expect((await dad.request("POST", "/v1/family/leave")).body.code).toBe("not_in_family");
    expect(env.ACCOUNTS.rows("family_names").map((r) => r.name)).toEqual(["Mum"]);
  });

  it("the owner leaving hands the family to who joined first; the last one out dissolves it", async () => {
    const env = appEnv();
    const { mum, dad, shelf } = await familyOfTwo(env);
    const invite = (await dad.request("POST", "/v1/family/invites")).body;
    const gran = await signedIn(env, "gran-phone-0004", "004444.gran.0004");
    await gran.request("POST", "/v1/family/join", { code: invite.code });
    await mum.request("PUT", `/v1/shelves/${shelf}/books/${bookId}`, { modifiedAt: "2026-11-29T08:00:00Z", book: storedBook(bookId, "Ours") });

    expect((await mum.request("POST", "/v1/family/leave")).body.outcome).toBe("handedOver");
    const family = await dad.family();
    expect(family.role).toBe("owner");
    expect(family.members.map((m) => [m.number, m.role])).toEqual([[1, "owner"], [2, "member"]]);
    expect((await gran.request("GET", `/v1/shelves/${shelf}/books`)).body.books).toHaveLength(1);

    expect((await gran.request("POST", "/v1/family/leave")).body.outcome).toBe("left");
    expect((await dad.request("POST", "/v1/family/leave")).body.outcome).toBe("dissolved");
    expect(env.ACCOUNTS.rows("shelves").filter((s) => s.kind === "family")).toEqual([]);
    expect(env.ACCOUNTS.rows("shelf_books").filter((b) => b.shelf_id === shelf)).toEqual([]);
    expect(env.ACCOUNTS.rows("family_invites")).toEqual([]);
  });

  it("only the owner removes members, and their invites go with them", async () => {
    const { env, mum, dad } = await familyOfTwo();
    const dadsInvite = (await dad.request("POST", "/v1/family/invites")).body;
    const members = (await mum.family()).members;
    const mumId = members.find((m) => m.role === "owner").id;
    const dadId = members.find((m) => m.role === "member").id;

    const refused = await dad.request("DELETE", `/v1/family/members/${mumId}`);
    expect(refused.status).toBe(403);
    expect(refused.body.code).toBe("not_owner");
    expect((await mum.request("DELETE", `/v1/family/members/${mumId}`)).body.code).toBe("not_found");

    const removed = await mum.request("DELETE", `/v1/family/members/${dadId}`);
    expect(removed.body.family.members).toHaveLength(1);
    expect(await dad.family()).toBeNull();
    const gran = await signedIn(env, "gran-phone-0004", "004444.gran.0004");
    expect((await gran.request("POST", "/v1/family/join", { code: dadsInvite.code })).body.code).toBe("invite_invalid");
  });
});

describe("deleting an account in a family", () => {
  it("hands the creator's family to another member, who keeps the books", async () => {
    const { env, mum, dad, shelf } = await familyOfTwo();
    await mum.request("PUT", `/v1/shelves/${shelf}/books/${bookId}`, { modifiedAt: "2026-11-29T08:00:00Z", book: storedBook(bookId, "Mum's photo") });
    const deleted = await mum.request("DELETE", "/v1/account");
    expect(deleted.body).toMatchObject({ deleted: true, family: "handedOver" });

    const family = await dad.family();
    expect(family).toMatchObject({ role: "owner", members: [{ you: true, number: 1 }] });
    expect((await dad.request("GET", `/v1/shelves/${shelf}/books/${bookId}`)).body.book.title).toBe("Mum's photo");
    // Nothing on the server points at the deleted account any more.
    const mumId = mum.account.id;
    for (const table of ["accounts", "shelves", "shelf_members", "shelf_books", "family_invites", "family_names", "family_departures", "account_devices"]) {
      expect(JSON.stringify(env.ACCOUNTS.rows(table))).not.toContain(mumId);
    }
  });

  it("dissolves a family nobody else is in, with its books", async () => {
    const env = appEnv();
    const mum = await signedIn(env, "mum-phone-0001", "001111.mum.0001");
    const shelf = (await mum.request("POST", "/v1/family", {})).body.family.id;
    await mum.request("POST", "/v1/family/invites");
    await mum.request("PUT", `/v1/shelves/${shelf}/books/${bookId}`, { modifiedAt: "2026-11-29T08:00:00Z", book: storedBook(bookId, "Mine") });
    expect((await mum.request("DELETE", "/v1/account")).body.family).toBe("dissolved");
    expect(env.ACCOUNTS.rows("shelves")).toEqual([]);
    expect(env.ACCOUNTS.rows("shelf_books")).toEqual([]);
    expect(env.ACCOUNTS.rows("family_invites")).toEqual([]);
  });

  it("a member's deletion just takes them out", async () => {
    const { env, mum, dad } = await familyOfTwo();
    await dad.request("POST", "/v1/family/name", { name: "Dad" });
    expect((await dad.request("DELETE", "/v1/account")).body.family).toBe("left");
    expect((await mum.family()).members.map((m) => m.name)).toEqual(["Mum"]);
    expect(env.ACCOUNTS.rows("family_names").map((r) => r.name)).toEqual(["Mum"]);
  });

  it("says nothing about a family when there wasn't one", async () => {
    const env = appEnv();
    const solo = await signedIn(env, "solo-0006", "006666.solo.0006");
    expect((await solo.request("DELETE", "/v1/account")).body).toMatchObject({ deleted: true, family: null });
  });
});

describe("switching families", () => {
  const year = 365 * 86_400_000;
  const ago = (ms) => new Date(Date.now() - ms).toISOString();

  it("waits 12 months after leaving before joining a different family, but can go back", async () => {
    const { env, mum, dad, shelf } = await familyOfTwo();
    const aunt = await signedIn(env, "aunt-phone-004", "004444.aunt.004");
    expect((await aunt.request("POST", "/v1/family", { name: "Aunt" })).status).toBe(200);
    const inviteTo = async (owner) => (await owner.request("POST", "/v1/family/invites")).body.code;

    expect((await dad.request("POST", "/v1/family/leave")).body.outcome).toBe("left");
    const refused = await dad.request("POST", "/v1/family/join", { code: await inviteTo(aunt) });
    expect(refused.status).toBe(409);
    expect(refused.body.code).toBe("switched_recently");
    expect(Date.parse(refused.body.until)).toBeGreaterThan(Date.now() + year - 60_000);
    expect(await dad.family()).toBeNull();

    // Back into the family he left: fine.
    const back = await dad.request("POST", "/v1/family/join", { code: await inviteTo(mum) });
    expect(back.status).toBe(200);
    expect(back.body.family.id).toBe(shelf);

    // Taken out by the owner counts too; a year on, he may join another.
    const dadHandle = (await mum.family()).members.find((m) => m.role === "member").id;
    expect((await mum.request("DELETE", `/v1/family/members/${dadHandle}`)).status).toBe(200);
    expect((await dad.request("POST", "/v1/family/join", { code: await inviteTo(aunt) })).body.code).toBe("switched_recently");
    env.ACCOUNTS.db.prepare("UPDATE family_departures SET left_at = ?1").run(ago(year + 86_400_000));
    expect((await dad.request("POST", "/v1/family/join", { code: await inviteTo(aunt) })).status).toBe(200);
  });

  it("doesn't count leaving a family you were alone in, and forgets a deleted account", async () => {
    const env = appEnv();
    const solo = await signedIn(env, "solo-0006", "006666.solo.0006");
    const aunt = await signedIn(env, "aunt-phone-004", "004444.aunt.004");
    await aunt.request("POST", "/v1/family", { name: "Aunt" });
    await solo.request("POST", "/v1/family", {});
    expect((await solo.request("POST", "/v1/family/leave")).body.outcome).toBe("dissolved");
    const invite = (await aunt.request("POST", "/v1/family/invites")).body.code;
    expect((await solo.request("POST", "/v1/family/join", { code: invite })).status).toBe(200);

    // Leaving with others staying is remembered, until the account is deleted.
    await solo.request("POST", "/v1/family/leave");
    expect(env.ACCOUNTS.rows("family_departures")).toHaveLength(1);
    await aunt.request("POST", "/v1/family/leave");
    expect((await solo.request("DELETE", "/v1/account")).status).toBe(200);
    expect(env.ACCOUNTS.rows("family_departures").map((r) => r.account_id)).not.toContain(solo.account.id);
  });
});

describe("Plus for the whole family", () => {
  const subscriptionFor = (expiresIn) =>
    signTransaction(
      storeAuthority,
      transactionPayload({ signedDate: Date.now() - 1000, purchaseDate: Date.now() - 1000, expiresDate: Date.now() + expiresIn }),
    );
  const plusEnv = () => appEnv({ USAGE: new SqliteDatabase() });

  it("needs a subscriber to create a family or invite, not to join", async () => {
    const env = plusEnv();
    const mum = await signedIn(env, "mum-phone-0001", "001111.mum.0001");
    const dad = await signedIn(env, "dad-phone-0002", "002222.dad.0002");

    const refused = await mum.request("POST", "/v1/family", { name: "Mum" });
    expect(refused.status).toBe(402);
    expect(refused.body.code).toBe("subscription_required");
    expect(await mum.family()).toBeNull();

    expect((await mum.request("POST", "/v1/subscription", { transaction: await subscriptionFor(30 * 86_400_000) })).status).toBe(200);
    expect((await mum.request("POST", "/v1/family", { name: "Mum" })).status).toBe(200);
    const invite = await mum.request("POST", "/v1/family/invites");
    expect(invite.status).toBe(200);

    // Dad doesn't subscribe, and joins.
    expect((await dad.request("POST", "/v1/family/join", { code: invite.body.code })).status).toBe(200);
    // Now he has Plus through the family, and may invite too.
    const plan = await dad.request("POST", "/v1/plan");
    expect(plan.body).toMatchObject({ subscribed: true, through: "family", subscription: { productId: "com.cliffdao.pagechime.plus.monthly" } });
    expect((await dad.request("POST", "/v1/family/invites")).status).toBe(200);
    expect((await mum.request("POST", "/v1/plan")).body).toMatchObject({ subscribed: true, through: "own" });
  });

  it("lifts the free limits for everyone in the family, until the subscription ends", async () => {
    const env = appEnv({ USAGE: new SqliteDatabase(), FREE_LIVE_READINGS_PER_DAY: "0" });
    const mum = await signedIn(env, "mum-phone-0001", "001111.mum.0001");
    const dad = await signedIn(env, "dad-phone-0002", "002222.dad.0002");
    // Signed in (Apple's keys are fetched then): now OpenAI answers fetches.
    vi.stubGlobal("fetch", vi.fn(async () => new Response(JSON.stringify({ choices: [{ message: { content: '{"sounds":[]}' } }] }))));
    const read = (phone) => phone.request("POST", "/v1/analyze", { text: "the wind blew", context: "", reading: { id: "r1", mode: "noBook" } });
    expect((await read(dad)).status).toBe(429);

    await mum.request("POST", "/v1/subscription", { transaction: await subscriptionFor(30 * 86_400_000) });
    await mum.request("POST", "/v1/family", { name: "Mum" });
    const { body: invite } = await mum.request("POST", "/v1/family/invites");
    await dad.request("POST", "/v1/family/join", { code: invite.code });
    expect((await read(dad)).status).toBe(200);

    // The subscription runs out: the family stays, Plus goes, and no more invites.
    env.USAGE.db.prepare("UPDATE subscriptions SET expires_at = ?1").run(Date.now() - 1000);
    expect((await read(dad)).status).toBe(429);
    expect((await dad.request("POST", "/v1/plan")).body).toMatchObject({ subscribed: false, through: null });
    expect((await mum.request("POST", "/v1/family/invites")).status).toBe(402);
    expect((await dad.family()).members).toHaveLength(2);
  });

  it("stops covering the family when the subscriber leaves it or deletes the account", async () => {
    const env = plusEnv();
    const mum = await signedIn(env, "mum-phone-0001", "001111.mum.0001");
    const dad = await signedIn(env, "dad-phone-0002", "002222.dad.0002");
    const gran = await signedIn(env, "gran-phone-003", "003333.gran.003");
    await mum.request("POST", "/v1/subscription", { transaction: await subscriptionFor(30 * 86_400_000) });
    await mum.request("POST", "/v1/family", { name: "Mum" });
    for (const phone of [dad, gran]) {
      const { body: invite } = await mum.request("POST", "/v1/family/invites");
      await phone.request("POST", "/v1/family/join", { code: invite.code });
    }
    expect((await dad.request("POST", "/v1/plan")).body.subscribed).toBe(true);

    await mum.request("POST", "/v1/family/leave");
    expect((await dad.request("POST", "/v1/plan")).body.subscribed).toBe(false);

    // Back in a family with her, then she deletes her account.
    // No Plus left in Dad's family: his invite is refused.
    expect((await dad.request("POST", "/v1/family/invites")).status).toBe(402);
    expect((await mum.request("POST", "/v1/family", { name: "Mum" })).status).toBe(200);
    const { body: again } = await mum.request("POST", "/v1/family/invites");
    await gran.request("POST", "/v1/family/leave");
    // A year later (no joining a different family sooner).
    env.ACCOUNTS.db.prepare("UPDATE family_departures SET left_at = ?1").run(new Date(Date.now() - 366 * 86_400_000).toISOString());
    expect((await gran.request("POST", "/v1/family/join", { code: again.code })).status).toBe(200);
    expect((await gran.request("POST", "/v1/plan")).body.subscribed).toBe(true);
    expect((await mum.request("DELETE", "/v1/account")).status).toBe(200);
    expect((await gran.request("POST", "/v1/plan")).body.subscribed).toBe(false);
  });

  it("shares one monthly AI budget across the subscriber and the family", async () => {
    // Each call: 5000 input, 10 output tokens = $0.000756; two fit in $0.002.
    const env = appEnv({ USAGE: new SqliteDatabase(), SUBSCRIPTION_MONTHLY_BUDGET: "0.002" });
    const mum = await signedIn(env, "mum-phone-0001", "001111.mum.0001");
    const dad = await signedIn(env, "dad-phone-0002", "002222.dad.0002");
    const outsider = await signedIn(env, "out-phone-0009", "009999.out.0009");
    await mum.request("POST", "/v1/subscription", { transaction: await subscriptionFor(30 * 86_400_000) });
    await mum.request("POST", "/v1/family", { name: "Mum" });
    const { body: invite } = await mum.request("POST", "/v1/family/invites");
    await dad.request("POST", "/v1/family/join", { code: invite.code });
    const usage = { prompt_tokens: 5000, completion_tokens: 10 };
    vi.stubGlobal("fetch", vi.fn(async () => new Response(JSON.stringify({ choices: [{ message: { content: '{"sounds":[]}' } }], usage }))));
    const read = (phone) => phone.request("POST", "/v1/analyze", { text: "the wind blew", context: "", reading: { id: "r1", mode: "noBook" } });

    expect((await read(mum)).status).toBe(200);
    expect((await read(dad)).status).toBe(200);
    expect((await read(mum)).status).toBe(200);
    // $0.0023 spent between them: the family is past this month's budget.
    const refused = await read(dad);
    expect(refused.status).toBe(429);
    expect(refused.body).toMatchObject({ code: "plan_limit", resetsAt: nextMonth(new Date()) });
    expect((await read(mum)).body.code).toBe("plan_limit");
    // Someone on the free plan isn't part of it.
    expect((await read(outsider)).status).toBe(200);
    // The plan doesn't hand the subscriber's transaction id to the family.
    const plan = (await dad.request("POST", "/v1/plan")).body;
    expect(plan.subscribed).toBe(true);
    expect(plan.subscription).not.toHaveProperty("id");
  });

  it("covers at most six accounts with one purchase", async () => {
    const env = plusEnv();
    const transaction = await subscriptionFor(30 * 86_400_000);
    // One Apple ID's purchase, signed in to seven accounts in turn on one phone.
    for (let n = 1; n <= 7; n++) {
      const phone = await signedIn(env, `shared-phone-${String(n).padStart(4, "0")}`, `00999${n}.acct.000${n}`);
      await phone.request("POST", "/v1/subscription", { transaction });
    }
    expect(env.USAGE.db.prepare("SELECT COUNT(*) AS n FROM subscription_accounts").get().n).toBe(6);
  });
});

describe("at the same time", () => {
  it("makes one family from two taps, and lets only one more in when one place is left", async () => {
    const env = appEnv({ FAMILY_MAX_MEMBERS: "2" });
    const mum = await signedIn(env, "mum-phone-0001", "001111.mum.0001");
    const created = await Promise.all([mum.request("POST", "/v1/family", { name: "Mum" }), mum.request("POST", "/v1/family", { name: "Mum" })]);
    expect(created.map((r) => r.status).sort()).toEqual([200, 409]);
    expect(env.ACCOUNTS.rows("shelves").filter((s) => s.kind === "family")).toHaveLength(1);

    const dad = await signedIn(env, "dad-phone-0002", "002222.dad.0002");
    const gran = await signedIn(env, "gran-phone-003", "003333.gran.003");
    const first = (await mum.request("POST", "/v1/family/invites")).body.code;
    const second = (await mum.request("POST", "/v1/family/invites")).body.code;
    const joined = await Promise.all([
      dad.request("POST", "/v1/family/join", { code: first }),
      gran.request("POST", "/v1/family/join", { code: second }),
    ]);
    expect(joined.map((r) => r.status).sort()).toEqual([200, 409]);
    expect((await mum.family()).members).toHaveLength(2);
  });

  it("uses a challenge once: a replayed sign-in is refused", async () => {
    const env = appEnv();
    const phone = await parent(env, "mum-phone-0001", "001111.mum.0001");
    const { body: c } = await phone.request("POST", "/v1/challenge");
    const body = { identityToken: await identityToken({ sub: "001111.mum.0001", nonce: await nonceFor(c.challenge) }), challenge: c.challenge };
    expect((await phone.request("POST", "/v1/auth/apple", body)).status).toBe(200);
    expect((await phone.request("POST", "/v1/auth/apple", body)).status).toBe(401);
  });

  it("answers a malformed sound address with 404, not an error", async () => {
    const phone = await parent(appEnv(), "mum-phone-0001", "001111.mum.0001");
    expect((await phone.request("GET", "/v1/sounds/%E0")).status).toBe(404);
  });
});
