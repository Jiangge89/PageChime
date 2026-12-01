// Plain JS so it can use node:sqlite (the worker's tsconfig has no Node types).
import { DatabaseSync } from "node:sqlite";
import { afterEach, describe, expect, it, vi } from "vitest";
import { handleRequest } from "../src/index";
import {
  costMicros,
  DEFAULT_DAILY_TOKEN_CAP,
  DEFAULT_DEVICE_DAILY_BUDGET,
  DEFAULT_SUBSCRIPTION_MONTHLY_BUDGET,
  deviceToday,
  estimateCost,
  recordUsage,
  subscriptionSpentThisMonth,
  tokensToday,
  usageReport,
} from "../src/usage";
import { testEnv } from "./helpers";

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

/** OpenAI answering with `content` and reporting these token counts. */
function stubOpenAI(content, usage = { prompt_tokens: 1500, completion_tokens: 40, prompt_tokens_details: { cached_tokens: 1280 } }) {
  const fetchMock = vi.fn(async () => new Response(JSON.stringify({ choices: [{ message: { content: JSON.stringify(content) } }], usage })));
  vi.stubGlobal("fetch", fetchMock);
  return fetchMock;
}

async function session(env) {
  const { token } = await (await handleRequest(new Request("https://api.test/v1/dev-session", { method: "POST" }), env)).json();
  return { Authorization: `Bearer ${token}`, "Content-Type": "application/json" };
}

const post = (env, auth, path, body) =>
  handleRequest(new Request(`https://api.test${path}`, { method: "POST", headers: auth, body: JSON.stringify(body) }), env);

describe("usage", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("prices tokens per model, cached input at the discount", () => {
    // gpt-4o-mini: $0.15 / M input, $0.075 / M cached, $0.60 / M output.
    expect(estimateCost("gpt-4o-mini", { prompt: 1_000_000, cached: 0, output: 0 })).toBeCloseTo(0.15);
    expect(estimateCost("gpt-4o-mini", { prompt: 1_000_000, cached: 1_000_000, output: 1_000_000 })).toBeCloseTo(0.675);
    expect(estimateCost("gpt-4o-mini-2024-07-18", { prompt: 1000, cached: 0, output: 0 })).toBeCloseTo(0.00015);
    expect(estimateCost("some-new-model", { prompt: 1, cached: 0, output: 1 })).toBeNull();
  });

  it("adds up calls by day, endpoint and model, and tokens by device", async () => {
    const db = new SqliteDatabase();
    const now = new Date("2026-11-28T10:00:00Z");
    const usage = { prompt: 1000, cached: 500, output: 100 };
    await recordUsage(db, [{ endpoint: "analyze", model: "gpt-4o-mini", usage }], "device-a", now);
    await recordUsage(db, [{ endpoint: "analyze", model: "gpt-4o-mini", usage }], "device-a", now);
    await recordUsage(db, [{ endpoint: "analyze-page", model: "gpt-4o-mini", usage }], "device-b", now);
    await recordUsage(db, [{ endpoint: "analyze", model: "gpt-4o-mini", usage }], "device-a", new Date("2026-11-29T01:00:00Z"));

    expect(await tokensToday(db, "device-a", now)).toBe(2200);
    expect(await tokensToday(db, "device-b", now)).toBe(1100);
    expect(await tokensToday(db, "device-c", now)).toBe(0);
    const report = await usageReport(db, 7, 2000, new Date("2026-11-29T12:00:00Z"));
    expect(report.totals.calls).toBe(4);
    expect(report.byEndpoint.find((e) => e.endpoint === "analyze")).toMatchObject({ calls: 3, promptTokens: 3000, cachedTokens: 1500, tokensPerCall: 1100 });
    expect(report.byDay.map((d) => [d.day, d.calls, d.devices, d.devicesAtCap])).toEqual([
      ["2026-11-29", 1, 1, 0],
      ["2026-11-28", 3, 2, 1],
    ]);
    expect(report.topDevices[0]).toMatchObject({ days: 2, calls: 3, tokens: 3300 });
    // Devices are hashed, never the session subject itself.
    expect(JSON.stringify(db.rows("usage_devices"))).not.toContain("device-a");
    // Only the period asked for.
    expect((await usageReport(db, 1, 2000, new Date("2026-11-29T12:00:00Z"))).totals.calls).toBe(1);
  });

  it("logs each endpoint's tokens, and never the text", async () => {
    const db = new SqliteDatabase();
    const env = testEnv({ ALLOW_DEV_SESSIONS: "true", USAGE: db });
    const auth = await session(env);
    stubOpenAI({ sounds: [{ id: "dog_bark", trigger: "the dog barked" }] });
    expect((await post(env, auth, "/v1/analyze", { text: "Then the dog barked at the moon." })).status).toBe(200);
    stubOpenAI({ cues: [{ id: "owl_hoot", trigger: "an owl hooted" }] });
    expect((await post(env, auth, "/v1/analyze-page", { text: "At night an owl hooted in the tree.", pageNumber: 1 })).status).toBe(200);
    stubOpenAI({ brief: "Characters: owl (owl_hoot).", sounds: ["owl_hoot"] }, { prompt_tokens: 900, completion_tokens: 60 });
    expect((await post(env, auth, "/v1/book/overview", { pages: ["At night an owl hooted.", "The end."] })).status).toBe(200);

    const rows = db.rows("usage_daily");
    expect(rows.map((r) => [r.endpoint, r.model, r.calls, r.prompt_tokens, r.cached_tokens, r.output_tokens]).sort()).toEqual([
      ["analyze", "gpt-4o-mini", 1, 1500, 1280, 40],
      ["analyze-page", "gpt-4o-mini", 1, 1500, 1280, 40],
      ["book-overview", "gpt-4o-mini", 1, 900, 0, 60],
    ]);
    const stored = JSON.stringify([rows, db.rows("usage_devices")]);
    for (const words of ["dog barked", "owl hooted", "moon"]) expect(stored).not.toContain(words);
  });

  it("stops a device's AI calls for the day once it reaches the cap", async () => {
    const db = new SqliteDatabase();
    const env = testEnv({ ALLOW_DEV_SESSIONS: "true", USAGE: db, DAILY_TOKEN_CAP: "3000" });
    const auth = await session(env);
    const fetchMock = stubOpenAI({ sounds: [] });
    expect((await post(env, auth, "/v1/analyze", { text: "Once upon a time." })).status).toBe(200);
    expect((await post(env, auth, "/v1/analyze", { text: "There was a bear." })).status).toBe(200);
    expect(fetchMock).toHaveBeenCalledTimes(2);

    // 3080 tokens used: the next call is refused without asking OpenAI.
    const refused = await post(env, auth, "/v1/analyze-page", { text: "The bear growled.", pageNumber: 1 });
    expect(refused.status).toBe(429);
    expect(await refused.json()).toMatchObject({ code: "daily_limit" });
    expect(fetchMock).toHaveBeenCalledTimes(2);

    // Another device isn't affected; nor are the library and shared plans.
    const other = await session(env);
    expect((await post(env, other, "/v1/analyze", { text: "Once upon a time." })).status).toBe(200);
    const library = await handleRequest(new Request("https://api.test/v1/library", { headers: auth }), env);
    expect(library.status).toBe(200);
  });

  it("counts what calls cost, batch at half price and unknown models at a small model's price", () => {
    const usage = { prompt: 1_000_000, cached: 0, output: 0 };
    expect(costMicros([{ endpoint: "analyze", model: "gpt-4o-mini", usage }])).toBe(150_000);
    expect(costMicros([{ endpoint: "improve-batch", model: "gpt-4o-mini", usage }])).toBe(75_000);
    // gpt-4.1-mini's $0.40 / M input, so an unpriced model isn't free.
    expect(costMicros([{ endpoint: "analyze", model: "some-new-model", usage }])).toBe(400_000);
    expect(costMicros([])).toBe(0);
  });

  it("adds up dollars by device per day and by subscription per month", async () => {
    const db = new SqliteDatabase();
    const now = new Date("2026-11-28T10:00:00Z");
    const usage = { prompt: 10_000, cached: 0, output: 1000 }; // $0.0021 with gpt-4o-mini
    await recordUsage(db, [{ endpoint: "analyze", model: "gpt-4o-mini", usage }], "device-a", now, "sub-1");
    await recordUsage(db, [{ endpoint: "analyze", model: "gpt-4o-mini", usage }], "device-b", now, "sub-1");
    await recordUsage(db, [{ endpoint: "analyze", model: "gpt-4o-mini", usage }], "device-c", now);
    await recordUsage(db, [{ endpoint: "analyze", model: "gpt-4o-mini", usage }], "device-a", new Date("2026-11-30T23:00:00Z"), "sub-1");

    expect(await deviceToday(db, "device-a", now)).toEqual({ tokens: 11_000, spent: 0.0021 });
    expect(await deviceToday(db, "device-z", now)).toEqual({ tokens: 0, spent: 0 });
    expect(await subscriptionSpentThisMonth(db, "sub-1", now)).toBeCloseTo(0.0063);
    // A new month starts over.
    expect(await subscriptionSpentThisMonth(db, "sub-1", new Date("2026-12-01T00:00:00Z"))).toBe(0);
    expect(await subscriptionSpentThisMonth(db, "sub-2", now)).toBe(0);
  });

  it("stops a device for the day once it has spent its budget, before the token cap", async () => {
    const db = new SqliteDatabase();
    // Each call: 220 new + 1280 cached input, 40 output tokens = $0.000153.
    const env = testEnv({ ALLOW_DEV_SESSIONS: "true", USAGE: db, DEVICE_DAILY_BUDGET: "0.0003" });
    const auth = await session(env);
    const fetchMock = stubOpenAI({ sounds: [] });
    expect((await post(env, auth, "/v1/analyze", { text: "Once upon a time." })).status).toBe(200);
    expect((await post(env, auth, "/v1/analyze", { text: "There was a bear." })).status).toBe(200);
    const refused = await post(env, auth, "/v1/analyze", { text: "The bear growled." });
    expect(refused.status).toBe(429);
    expect(await refused.json()).toMatchObject({ code: "daily_limit" });
    expect(fetchMock).toHaveBeenCalledTimes(2);
    // Another device has its own budget.
    expect((await post(env, await session(env), "/v1/analyze", { text: "Once upon a time." })).status).toBe(200);
  });

  it("has budgets far above a heavy reading day, and a subscription's about what it brings in", () => {
    // A heavy day is ~$0.04 (three new books, a few readings without one).
    expect(DEFAULT_DEVICE_DAILY_BUDGET).toBeGreaterThanOrEqual(0.1);
    // A yearly subscription brings in ~$2.83 a month after Apple's 15%.
    expect(DEFAULT_SUBSCRIPTION_MONTHLY_BUDGET).toBeGreaterThanOrEqual(2.5);
    expect(DEFAULT_SUBSCRIPTION_MONTHLY_BUDGET).toBeLessThanOrEqual(4.24);
  });

  it("has a generous default cap", () => {
    // A 30-page book with pictures is ~130k tokens, a reading without photos ~60k.
    expect(DEFAULT_DAILY_TOKEN_CAP).toBeGreaterThanOrEqual(1_000_000);
  });

  it("works without the database: nothing logged, nothing capped", async () => {
    const env = testEnv({ ALLOW_DEV_SESSIONS: "true" });
    const auth = await session(env);
    stubOpenAI({ sounds: [] });
    expect((await post(env, auth, "/v1/analyze", { text: "Once upon a time." })).status).toBe(200);
  });

  it("still answers when logging fails", async () => {
    const broken = { prepare: () => ({ bind() { return this; }, run: async () => { throw new Error("D1 down"); }, all: async () => { throw new Error("D1 down"); } }) };
    const env = testEnv({ ALLOW_DEV_SESSIONS: "true", USAGE: broken });
    const auth = await session(env);
    stubOpenAI({ sounds: [{ id: "dog_bark", trigger: "the dog barked" }] });
    const response = await post(env, auth, "/v1/analyze", { text: "Then the dog barked." });
    expect(response.status).toBe(200);
  });
});

describe("cost dashboard", () => {
  afterEach(() => vi.unstubAllGlobals());

  async function withUsage() {
    const db = new SqliteDatabase();
    await recordUsage(db, [{ endpoint: "analyze", model: "gpt-4o-mini", usage: { prompt: 1500, cached: 1280, output: 40 } }], "device-a");
    return db;
  }

  it("is not there without an admin token", async () => {
    const env = testEnv({ USAGE: await withUsage() });
    expect((await handleRequest(new Request("https://api.test/admin/usage"), env)).status).toBe(404);
    expect((await handleRequest(new Request("https://api.test/v1/admin/usage"), env)).status).toBe(404);
  });

  it("asks for the admin token, as a browser password or a bearer token", async () => {
    const env = testEnv({ USAGE: await withUsage(), ADMIN_TOKEN: "s3cret-admin" });
    const page = await handleRequest(new Request("https://api.test/admin/usage"), env);
    expect(page.status).toBe(401);
    expect(page.headers.get("WWW-Authenticate")).toContain("Basic");
    const wrong = await handleRequest(new Request("https://api.test/admin/usage", { headers: { Authorization: `Basic ${btoa("admin:nope")}` } }), env);
    expect(wrong.status).toBe(401);
    // A device's session token is no admin token.
    const devEnv = { ...env, ALLOW_DEV_SESSIONS: "true" };
    const auth = await session(devEnv);
    expect((await handleRequest(new Request("https://api.test/v1/admin/usage", { headers: auth }), devEnv)).status).toBe(401);

    const html = await handleRequest(new Request("https://api.test/admin/usage", { headers: { Authorization: `Basic ${btoa("admin:s3cret-admin")}` } }), env);
    expect(html.status).toBe(200);
    expect(html.headers.get("Content-Type")).toContain("text/html");
    expect(html.headers.get("Cache-Control")).toBe("no-store");
    const text = await html.text();
    expect(text).toContain("PageChime AI costs");
    expect(text).toContain("analyze");

    const json = await handleRequest(new Request("https://api.test/v1/admin/usage?days=30", { headers: { Authorization: "Bearer s3cret-admin" } }), env);
    expect(json.status).toBe(200);
    const report = await json.json();
    expect(report.days).toBe(30);
    expect(report.cap).toBe(DEFAULT_DAILY_TOKEN_CAP);
    expect(report.byEndpoint[0]).toMatchObject({ endpoint: "analyze", calls: 1, cachedTokens: 1280 });
    expect(report.totals.cost).toBeGreaterThan(0);
  });
});
