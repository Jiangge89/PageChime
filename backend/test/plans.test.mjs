// Plain JS so it can use node:sqlite (the worker's tsconfig has no Node types).
import { DatabaseSync } from "node:sqlite";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import { handleRequest } from "../src/index";
import { DEFAULT_FREE_TIER, freeTier, nextMonth } from "../src/plans";
import { DeviceCheckError } from "../src/deviceCheck";
import { testEnv } from "./helpers";
import { createStoreAuthority, signTransaction, signXcodeTransaction, transactionPayload } from "./storeHelpers";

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
}

/** DeviceCheck as Apple keeps it: two bits and a month per device token. */
class FakeDeviceCheck {
  bits = new Map();
  calls = [];
  async query(token, environment) {
    this.calls.push(["query", token, environment]);
    return this.bits.get(token) ?? { bit0: false, bit1: false, lastUpdate: null };
  }
  async update(token, environment, bits) {
    this.calls.push(["update", token, environment, bits]);
    this.bits.set(token, { ...bits, lastUpdate: new Date().toISOString().slice(0, 7) });
  }
}

const JPEG = "/9j/4AAQSkZJRgABAQ==";
let authority;
let openAIBodies;

beforeAll(async () => {
  authority = await createStoreAuthority();
});

function stubOpenAI(content = { cues: [], ambience: null, upcoming: [], elements: [], sounds: [] }) {
  openAIBodies = [];
  vi.stubGlobal(
    "fetch",
    vi.fn(async (_url, init) => {
      openAIBodies.push(JSON.parse(init.body));
      return new Response(JSON.stringify({ choices: [{ message: { content: JSON.stringify(content) } }] }));
    }),
  );
}

const sentPicture = (body) => JSON.stringify(body.messages ?? body.input).includes("data:image/jpeg");

/** One install: its own dev session. */
async function device(env, options = {}) {
  const { token } = await (await handleRequest(new Request("https://api.test/v1/dev-session", { method: "POST" }), env)).json();
  const call = async (path, body) => {
    const response = await handleRequest(
      new Request(`https://api.test${path}`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
        body: JSON.stringify(body ?? {}),
      }),
      env,
      { appStoreRoot: authority.rootDer, deviceCheck: null, ...options },
    );
    return { status: response.status, body: await response.json() };
  };
  return {
    plan: (body) => call("/v1/plan", body),
    page: (scan, body = {}) => call("/v1/analyze-page", { text: "The wind blew.", image: JPEG, pageNumber: 1, scan, ...body }),
    sharedPage: (scan) => call("/v1/books/9780064431781/pages", { text: "The wind blew.", image: JPEG, pageNumber: 1, scan, language: "en" }),
    analyze: (reading) => call("/v1/analyze", { text: "the wind blew", context: "", ...(reading ? { reading } : {}) }),
    subscribe: (transaction) => call("/v1/subscription", { transaction }),
    call,
  };
}

const env = (overrides = {}) => testEnv({ ALLOW_DEV_SESSIONS: "true", USAGE: new SqliteDatabase(), ...overrides });

describe("free tier config", () => {
  it("uses the design doc's provisional numbers unless overridden", () => {
    expect(freeTier({})).toEqual(DEFAULT_FREE_TIER);
    expect(DEFAULT_FREE_TIER).toMatchObject({ bookScansPerMonth: 3, liveReadingsPerDay: 2 });
    // There are no free families (src/entitlement.ts).
    expect(DEFAULT_FREE_TIER).not.toHaveProperty("familyMembers");
    expect(freeTier({ FREE_BOOK_SCANS_PER_MONTH: "5", FREE_LIVE_READINGS_PER_DAY: "x" })).toMatchObject({
      bookScansPerMonth: 5,
      liveReadingsPerDay: 2,
    });
    expect(nextMonth(new Date("2026-12-31T23:00:00Z"))).toBe("2027-01-01T00:00:00.000Z");
  });
});

describe("plan", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("tells a new device its free allowance", async () => {
    const { status, body } = await (await device(env())).plan();
    expect(status).toBe(200);
    expect(body).toMatchObject({
      subscribed: false,
      subscription: null,
      through: null,
      products: ["com.cliffdao.pagechime.plus.monthly", "com.cliffdao.pagechime.plus.yearly"],
      free: {
        provisional: true,
        enforced: true,
        bookScans: { limit: 3, used: 0, remaining: 3 },
        liveReadings: { limit: 2, used: 0, remaining: 2 },
        privateImprovements: { perBook: 2, perMonth: 5 },
      },
      deviceCheck: "off",
    });
  });

  it("needs a session and the database", async () => {
    const response = await handleRequest(new Request("https://api.test/v1/plan", { method: "POST" }), env());
    expect(response.status).toBe(401);
    expect((await (await device(env({ USAGE: undefined }))).plan()).status).toBe(503);
  });
});

describe("whole-book scans", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("analyzes pictures of three books a month, then words only", async () => {
    stubOpenAI();
    const phone = await device(env());
    for (const book of ["book-1", "book-2", "book-3"]) {
      const { status, body } = await phone.page(book);
      expect(status).toBe(200);
      expect(body.pictureSkipped).toBeUndefined();
    }
    // The same book again (more pages, a retake) is free.
    expect((await phone.page("book-1")).body.pictureSkipped).toBeUndefined();
    expect(openAIBodies.every(sentPicture)).toBe(true);
    expect((await phone.plan()).body.free.bookScans).toMatchObject({ used: 3, remaining: 0 });

    const fourth = await phone.page("book-4");
    expect(fourth.status).toBe(200);
    expect(fourth.body.pictureSkipped).toBe(true);
    expect(sentPicture(openAIBodies.at(-1))).toBe(false);
    // Into the shared plan, likewise from the words.
    expect((await phone.sharedPage("book-4")).body.pictureSkipped).toBe(true);
    expect(sentPicture(openAIBodies.at(-1))).toBe(false);
    expect((await phone.page("book-1")).body.pictureSkipped).toBeUndefined();
  });

  it("doesn't let one scan id stand for every book", async () => {
    stubOpenAI();
    const phone = await device(env({ FREE_PICTURES_PER_SCAN: "3" }));
    for (let n = 0; n < 3; n++) expect((await phone.page("book-1")).body.pictureSkipped).toBeUndefined();
    expect((await phone.page("book-1")).body.pictureSkipped).toBe(true);
  });

  it("with DeviceCheck on, gives free pictures only to a phone that showed its token this month", async () => {
    stubOpenAI();
    const deviceCheck = new FakeDeviceCheck();
    const phone = await device(env(), { deviceCheck });
    expect((await phone.page("book-1")).body.pictureSkipped).toBe(true);
    await phone.plan({ deviceToken: "token-1" });
    expect((await phone.page("book-1")).body.pictureSkipped).toBeUndefined();

    // Apple refused the token: no free pictures. Apple down: allowed.
    const refused = await device(env(), { deviceCheck: { query: async () => { throw new DeviceCheckError("bad token", 400); }, update: async () => {} } });
    await refused.plan({ deviceToken: "garbage" });
    expect((await refused.page("book-1")).body.pictureSkipped).toBe(true);
    const appleDown = await device(env(), { deviceCheck: { query: async () => { throw new DeviceCheckError("unavailable", 503); }, update: async () => {} } });
    await appleDown.plan({ deviceToken: "token-2" });
    expect((await appleDown.page("book-1")).body.pictureSkipped).toBeUndefined();
  });

  it("doesn't call the AI for a wordless page whose picture can't be analyzed", async () => {
    stubOpenAI();
    const phone = await device(env({ FREE_BOOK_SCANS_PER_MONTH: "0" }));
    const { status, body } = await phone.page("book-1", { text: "" });
    expect(status).toBe(200);
    expect(body).toEqual({ cues: [], ambience: null, upcoming: [], elements: [], arrival: null, pictureSkipped: true });
    expect(openAIBodies).toHaveLength(0);
  });

  it("counts each install on its own, and pages without pictures never", async () => {
    stubOpenAI();
    const e = env({ FREE_BOOK_SCANS_PER_MONTH: "1" });
    const a = await device(e);
    expect((await a.page("x")).body.pictureSkipped).toBeUndefined();
    expect((await a.page("y")).body.pictureSkipped).toBe(true);
    expect((await a.page("y", { image: undefined })).body.pictureSkipped).toBeUndefined();
    expect((await (await device(e)).page("y")).body.pictureSkipped).toBeUndefined();
  });

  it("can be switched off, and fails open without a database", async () => {
    stubOpenAI();
    const off = await device(env({ FREE_LIMITS: "false", FREE_BOOK_SCANS_PER_MONTH: "0" }));
    expect((await off.page("a")).body.pictureSkipped).toBeUndefined();
    const broken = { prepare: () => ({ bind: () => ({ run: async () => { throw new Error("D1 down"); }, all: async () => { throw new Error("D1 down"); } }) }) };
    expect((await (await device(env({ USAGE: broken, FREE_BOOK_SCANS_PER_MONTH: "0" }))).page("a")).body.pictureSkipped).toBeUndefined();
  });
});

describe("live analysis without a book", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("is free for the first two readings a day, then 429 free_limit", async () => {
    stubOpenAI();
    const phone = await device(env());
    for (let i = 0; i < 3; i++) expect((await phone.analyze({ id: "r1", mode: "noBook" })).status).toBe(200);
    expect((await phone.analyze({ id: "r2", mode: "noBook" })).status).toBe(200);
    const third = await phone.analyze({ id: "r3", mode: "noBook" });
    expect(third.status).toBe(429);
    expect(third.body).toMatchObject({ code: "free_limit", limit: "liveReadings", perDay: 2 });
    // Readings already started carry on; books have their own, larger allowance.
    expect((await phone.analyze({ id: "r1", mode: "noBook" })).status).toBe(200);
    expect((await phone.analyze({ id: "r4", mode: "wholeBook" })).status).toBe(200);
    expect((await phone.analyze({ id: "r5", mode: "cover" })).status).toBe(200);
    // Not saying which reading it is counts as reading without a book.
    expect((await phone.analyze()).status).toBe(429);
    expect((await phone.plan()).body.free.liveReadings).toMatchObject({ used: 2, remaining: 0 });
  });

  it("limits a free phone that says every reading is of a book", async () => {
    stubOpenAI();
    const phone = await device(env({ FREE_BOOK_READINGS_PER_DAY: "2" }));
    for (const id of ["b1", "b2", "b1"]) expect((await phone.analyze({ id, mode: "wholeBook" })).status).toBe(200);
    const third = await phone.analyze({ id: "b3", mode: "cover" });
    expect(third.status).toBe(429);
    expect(third.body).toMatchObject({ code: "free_limit", limit: "bookReadings", perDay: 2 });
  });

  it("limits free cover guesses and book overviews a day", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => new Response(JSON.stringify({ choices: [{ message: { content: '{"sounds":[],"ambience":[],"brief":""}' } }] }))));
    const phone = await device(env({ FREE_COVER_GUESSES_PER_DAY: "1", FREE_OVERVIEWS_PER_DAY: "1" }));
    const predict = () => phone.call("/v1/book/predict", { title: "The Owl", language: "en" });
    const overview = () => phone.call("/v1/book/overview", { pages: ["The wind blew.", "The owl hooted."], language: "en" });
    expect((await predict()).status).toBe(200);
    expect(await predict()).toMatchObject({ status: 429, body: { code: "free_limit", limit: "coverGuesses" } });
    expect((await overview()).status).toBe(200);
    expect(await overview()).toMatchObject({ status: 429, body: { code: "free_limit", limit: "overviews" } });
  });
});

describe("subscription", () => {
  afterEach(() => vi.unstubAllGlobals());

  const fresh = (overrides = {}) =>
    transactionPayload({ signedDate: Date.now() - 1000, purchaseDate: Date.now() - 1000, expiresDate: Date.now() + 7 * 86_400_000, ...overrides });

  it("verifies the App Store transaction and lifts the free limits", async () => {
    stubOpenAI();
    const phone = await device(env({ FREE_BOOK_SCANS_PER_MONTH: "0", FREE_LIVE_READINGS_PER_DAY: "0" }));
    expect((await phone.page("a")).body.pictureSkipped).toBe(true);
    expect((await phone.analyze({ id: "r1", mode: "noBook" })).status).toBe(429);

    const { status, body } = await phone.subscribe(await signTransaction(authority, fresh()));
    expect(status).toBe(200);
    expect(body.subscribed).toBe(true);
    expect(body.subscription).toMatchObject({ productId: "com.cliffdao.pagechime.plus.monthly", environment: "Sandbox", trial: true });
    expect((await phone.page("a")).body.pictureSkipped).toBeUndefined();
    expect((await phone.analyze({ id: "r1", mode: "noBook" })).status).toBe(200);
    expect((await phone.plan()).body.subscribed).toBe(true);
  });

  it("learns of a refund from the App Store's notification, with no phone involved", async () => {
    const e = env();
    const phone = await device(e);
    await phone.subscribe(await signTransaction(authority, fresh()));
    expect((await phone.plan()).body.subscribed).toBe(true);

    const notify = async (payload, options = {}) => {
      const response = await handleRequest(
        new Request("https://api.test/v1/appstore/notifications", { method: "POST", body: JSON.stringify({ signedPayload: payload }) }),
        e,
        { appStoreRoot: authority.rootDer, ...options },
      );
      return { status: response.status, body: await response.json() };
    };
    const refunded = await signTransaction(authority, fresh({ signedDate: Date.now(), revocationDate: Date.now() - 500 }));
    const notification = (data) =>
      signTransaction(authority, {
        notificationType: "REFUND",
        notificationUUID: "6f0c6c35-2b2a-4f4b-9e5e-0d1b2c3d4e5f",
        signedDate: Date.now(),
        version: "2.0",
        data: { bundleId: "com.cliffdao.pagechime", environment: "Sandbox", signedTransactionInfo: refunded, ...data },
      });

    // Someone else's app, or a payload not signed by Apple: refused, nothing changes.
    expect((await notify(await notification({ bundleId: "com.example.other" }))).status).toBe(400);
    const otherAuthority = await createStoreAuthority();
    const forged = await signTransaction(otherAuthority, JSON.parse(atob((await notification({})).split(".")[1].replace(/-/g, "+").replace(/_/g, "/"))));
    expect((await notify(forged)).status).toBe(400);
    expect((await phone.plan()).body.subscribed).toBe(true);

    expect(await notify(await notification({}))).toEqual({ status: 200, body: { ok: true } });
    expect((await phone.plan()).body.subscribed).toBe(false);
  });

  it("stops counting a phone that hasn't been seen with the subscription for 30 days", async () => {
    const e = env();
    const phone = await device(e);
    await phone.subscribe(await signTransaction(authority, fresh({ expiresDate: Date.now() + 365 * 86_400_000 })));
    e.USAGE.db.prepare("UPDATE subscription_owners SET seen_at = ?1").run(Date.now() - 31 * 86_400_000);
    expect((await phone.plan()).body.subscribed).toBe(false);
    // Opening the app sends the transaction again.
    await phone.subscribe(await signTransaction(authority, fresh({ expiresDate: Date.now() + 365 * 86_400_000 })));
    expect((await phone.plan()).body.subscribed).toBe(true);
  });

  it("keeps the daily token cap for subscribers", async () => {
    const usage = { prompt_tokens: 5000, completion_tokens: 10 };
    vi.stubGlobal("fetch", vi.fn(async () => new Response(JSON.stringify({ choices: [{ message: { content: '{"sounds":[]}' } }], usage }))));
    const phone = await device(env({ DAILY_TOKEN_CAP: "4000" }));
    await phone.subscribe(await signTransaction(authority, fresh()));
    expect((await phone.analyze({ id: "r1", mode: "noBook" })).status).toBe(200);
    const capped = await phone.analyze({ id: "r1", mode: "noBook" });
    expect(capped.status).toBe(429);
    expect(capped.body.code).toBe("daily_limit");
  });

  it("doesn't count an expired or refunded subscription, and the newest copy wins", async () => {
    const phone = await device(env());
    expect((await phone.subscribe(await signTransaction(authority, fresh({ expiresDate: Date.now() - 1000 })))).body.subscribed).toBe(false);
    expect((await phone.subscribe(await signTransaction(authority, fresh()))).body.subscribed).toBe(true);
    // An older copy (signed before) doesn't undo the renewal.
    const older = fresh({ signedDate: Date.now() - 60_000, expiresDate: Date.now() - 1000 });
    expect((await phone.subscribe(await signTransaction(authority, older))).body.subscribed).toBe(true);
    const refunded = fresh({ signedDate: Date.now(), revocationDate: Date.now() });
    expect((await phone.subscribe(await signTransaction(authority, refunded))).body.subscribed).toBe(false);
  });

  it("rejects forged transactions, unknown products and too many devices", async () => {
    const e = env({ SUBSCRIPTION_DEVICES: "1" });
    const a = await device(e);
    const other = await createStoreAuthority();
    expect((await a.subscribe(await signTransaction(other, fresh()))).status).toBe(400);
    expect((await a.subscribe("nonsense")).status).toBe(400);
    expect((await a.subscribe(await signTransaction(authority, fresh({ productId: "com.cliffdao.pagechime.coins" })))).body.error).toMatch(/unknown product/);

    const jws = await signTransaction(authority, fresh());
    expect((await a.subscribe(jws)).body.subscribed).toBe(true);
    const b = await device(e);
    const second = await b.subscribe(jws);
    expect(second.status).toBe(409);
    expect(second.body.code).toBe("too_many_devices");
    // The first device can keep refreshing it.
    expect((await a.subscribe(jws)).status).toBe(200);
  });

  it("accepts Xcode test transactions only on a development server", async () => {
    const jws = await signXcodeTransaction(fresh());
    expect((await (await device(env())).subscribe(jws)).body.subscribed).toBe(true);
    // Production has no dev sessions; check the verifier directly.
    const { verifyTransaction } = await import("../src/appStore");
    await expect(verifyTransaction(jws, { rootCertificate: authority.rootDer, bundleId: "com.cliffdao.pagechime" })).rejects.toThrow(/Xcode/);
  });
});

describe("DeviceCheck", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("remembers a used-up month across a reinstall", async () => {
    stubOpenAI();
    const apple = new FakeDeviceCheck();
    const e = env({ FREE_BOOK_SCANS_PER_MONTH: "2" });
    const first = await device(e, { deviceCheck: apple });
    expect((await first.plan({ deviceToken: "phone-1" })).body.deviceCheck).toBe("on");
    await first.page("a");
    await first.plan({ deviceToken: "phone-1" });
    expect(apple.calls.filter(([kind]) => kind === "update")).toHaveLength(0);
    await first.page("b");
    await first.plan({ deviceToken: "phone-1" });
    expect(apple.calls.filter(([kind]) => kind === "update")).toEqual([["update", "phone-1", "development", { bit0: true, bit1: false }]]);
    // Told once.
    await first.plan({ deviceToken: "phone-1" });
    expect(apple.calls.filter(([kind]) => kind === "update")).toHaveLength(1);

    // Reinstalled: a new App Attest key, the same phone.
    const again = await device(e, { deviceCheck: apple });
    const plan = (await again.plan({ deviceToken: "phone-1" })).body;
    expect(plan.free.bookScans).toMatchObject({ used: 0, remaining: 0 });
    expect((await again.page("c")).body.pictureSkipped).toBe(true);

    // Another phone isn't affected.
    const other = await device(e, { deviceCheck: apple });
    expect((await other.plan({ deviceToken: "phone-2" })).body.free.bookScans.remaining).toBe(2);
  });

  it("ignores bits set in an earlier month", async () => {
    const apple = new FakeDeviceCheck();
    apple.bits.set("phone-1", { bit0: true, bit1: false, lastUpdate: "2020-01" });
    const phone = await device(env(), { deviceCheck: apple });
    expect((await phone.plan({ deviceToken: "phone-1" })).body.free.bookScans.remaining).toBe(3);
  });

  it("carries on without it: not configured, no token, or Apple failing", async () => {
    expect((await (await device(env())).plan({ deviceToken: "t" })).body.deviceCheck).toBe("off");
    const apple = new FakeDeviceCheck();
    expect((await (await device(env(), { deviceCheck: apple })).plan()).body.deviceCheck).toBe("unavailable");
    const failing = { query: async () => { throw new Error("401"); }, update: async () => {} };
    const plan = (await (await device(env(), { deviceCheck: failing })).plan({ deviceToken: "t" })).body;
    expect(plan.deviceCheck).toBe("unavailable");
    expect(plan.free.bookScans.remaining).toBe(3);
  });
});
