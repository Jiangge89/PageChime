// Plain JS so it can use node:sqlite (the worker's tsconfig has no Node types).
import { DatabaseSync } from "node:sqlite";
import { afterEach, describe, expect, it, vi } from "vitest";
import { SoundCatalog } from "../src/analyze";
import { CATALOG } from "../src/catalog";
import {
  decideImprovement,
  DEFAULT_IMPROVE_CONFIG,
  deleteExpired,
  improveConfig,
  hashedPages,
  improvedPlan,
  improveMessage,
  parseCheck,
  parseSignals,
  parseUpload,
  recoverCues,
  runImprovements,
  storeUpload,
  submitBatch,
  collectBatches,
} from "../src/improve";
import { handleRequest, handleScheduled } from "../src/index";
import { fingerprint, fnv1a, loadSharedBook, tokens } from "../src/shared";
import { estimateCost, usageReport } from "../src/usage";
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

const catalog = new SoundCatalog(CATALOG);
const ok = { wrong: 0, rating: null, missed: 0, late: 0, lost: 0, expected: 20 };
const BOOK = "0B8E2C9A-1F3D-4E5A-9B6C-7D8E9F0A1B2C";
const reading = (n) => `5D1E2F3A-4B5C-4D6E-8F70-81920A3B4C${String(n).padStart(2, "0")}`;
// Original text, written for these tests.
const PAGE_1 = "Pip the puppy ran into the garden. The dog barked at a little frog by the pond.";
const PAGE_2 = "Then the rain came down and thunder rolled over the hill. Pip ran home.";

function upload(overrides = {}) {
  return {
    book: {
      id: BOOK,
      language: "en",
      isbn: "9780000000002",
      title: "Pip in the rain",
      planVersion: 1,
      pages: [
        { number: 1, text: PAGE_1, cues: [{ id: "dog_bark", trigger: "the dog barked" }], ambience: ["farm_ambience"], elements: [], upcoming: [] },
        { number: 2, text: PAGE_2, cues: [{ id: "thunder", trigger: "thunder rolled" }], ambience: null, elements: [], upcoming: [] },
      ],
    },
    readings: [
      {
        id: reading(1),
        startedAt: "2026-11-29T19:00:00Z",
        signals: { ...ok, wrong: 1, expected: 4 },
        heard: [
          { at: 1.2, page: 1, text: "Pip the puppy ran into the garden", fromBook: true },
          { at: 4.0, page: 1, text: "the dog barked at a little frog by the pond", fromBook: true },
          { at: 9.5, page: 2, text: "then the rain came down and thunder rolled over the hill", fromBook: true },
        ],
        played: [
          { at: 4.5, page: 1, soundID: "dog_bark", source: "page", trigger: "the dog barked" },
          { at: 5.1, page: 1, soundID: "frog_croak", source: "live", trigger: "a little frog", late: true },
          { at: 10.0, page: 2, soundID: "thunder", source: "page", trigger: "thunder rolled" },
        ],
        wrong: [{ at: 11, page: 2, soundID: "thunder", trigger: "thunder rolled", replacement: "storm" }],
        pageEvents: [{ at: 9, page: 2, kind: "followed" }],
      },
    ],
    retention: "7d",
    share: true,
    ...overrides,
  };
}

function improveEnv(overrides = {}) {
  return testEnv({
    ALLOW_DEV_SESSIONS: "true",
    IMPROVE: new SqliteDatabase(),
    USAGE: new SqliteDatabase(),
    BOOKS: new SqliteDatabase(),
    OPENAI_BOOK_MODEL: "gpt-5.6-luna",
    ...overrides,
  });
}

async function session(env, device = "simulator-1") {
  const response = await handleRequest(
    new Request("https://api.test/v1/dev-session", { method: "POST", body: JSON.stringify({ device }) }),
    env,
  );
  const { token } = await response.json();
  return { Authorization: `Bearer ${token}`, "Content-Type": "application/json" };
}

const post = (env, path, headers, body) =>
  handleRequest(new Request(`https://api.test${path}`, { method: "POST", headers, body: JSON.stringify(body) }), env);
const get = (env, path, headers) => handleRequest(new Request(`https://api.test${path}`, { headers }), env);

/** A fake OpenAI Files + Batches API answering each job with `answer(jobId)`. */
function fakeBatchAPI(answer, { status = "completed" } = {}) {
  const files = new Map();
  const batches = new Map();
  const deleted = [];
  let n = 0;
  const fetchMock = vi.fn(async (url, init = {}) => {
    const path = new URL(url).pathname;
    const method = init.method ?? "GET";
    if (path === "/v1/files" && method === "POST") {
      const file = init.body.get("file");
      const id = `file-in-${++n}`;
      files.set(id, await file.text());
      return Response.json({ id });
    }
    if (path === "/v1/batches" && method === "POST") {
      const body = JSON.parse(init.body);
      const id = `batch_${++n}`;
      batches.set(id, { ...body, status: "in_progress" });
      return Response.json({ id, status: "validating" });
    }
    const batch = path.match(/^\/v1\/batches\/(.+)$/);
    if (batch) {
      const b = batches.get(batch[1]);
      if (b.status !== "in_progress") return Response.json(b);
      if (status !== "completed") return Response.json({ id: batch[1], status });
      const lines = files.get(b.input_file_id).trim().split("\n").map((l) => JSON.parse(l));
      const output = lines
        .map((line) => {
          const jobId = Number(line.custom_id.replace("improve-", ""));
          const content = answer(jobId, line);
          return JSON.stringify({
            custom_id: line.custom_id,
            response: {
              status_code: 200,
              body: {
                output: [{ type: "message", content: [{ type: "output_text", text: JSON.stringify(content) }] }],
                usage: { input_tokens: 4000, output_tokens: 600, input_tokens_details: { cached_tokens: 1000 } },
              },
            },
          });
        })
        .join("\n");
      const outId = `file-out-${++n}`;
      files.set(outId, output);
      return Response.json({ id: batch[1], status: "completed", output_file_id: outId });
    }
    const content = path.match(/^\/v1\/files\/(.+)\/content$/);
    if (content) return new Response(files.get(content[1]));
    const file = path.match(/^\/v1\/files\/(.+)$/);
    if (file && method === "DELETE") {
      deleted.push(file[1]);
      files.delete(file[1]);
      return Response.json({ deleted: true });
    }
    return new Response("unexpected", { status: 500 });
  });
  return { fetchMock, files, batches, deleted };
}

afterEach(() => vi.unstubAllGlobals());

describe("the 5.4 rule", () => {
  it("always improves after a sound was marked wrong", () => {
    expect(decideImprovement([{ ...ok, wrong: 1 }], 0)).toMatchObject({ improve: true, reason: "feedback" });
  });

  it("always improves after 1-3 stars, not after 4 or 5", () => {
    for (const rating of [1, 2, 3]) expect(decideImprovement([{ ...ok, rating }], 0)).toMatchObject({ improve: true, reason: "rating" });
    for (const rating of [4, 5]) expect(decideImprovement([{ ...ok, rating }], 0)).toMatchObject({ improve: false, reason: null });
  });

  it("improves when problems are more than 15% of the sounds that should have played", () => {
    // 2 of 10 = 20%.
    expect(decideImprovement([{ ...ok, missed: 1, late: 1, expected: 10 }], 0)).toMatchObject({ improve: true, reason: "problems", problems: 2 });
    // 2 of 20 = 10%, and fewer than 3.
    expect(decideImprovement([{ ...ok, missed: 1, lost: 1, expected: 20 }], 0)).toMatchObject({ improve: false });
    // Exactly 15% isn't above it.
    expect(decideImprovement([{ ...ok, missed: 1, late: 2, expected: 20 }], 0).improve).toBe(true); // 3 problems
    expect(decideImprovement([{ ...ok, missed: 1, late: 2, expected: 20 }], 0, { ...DEFAULT_IMPROVE_CONFIG, minProblems: 4 }).improve).toBe(false);
  });

  it("improves at 3 or more problems whatever the share", () => {
    expect(decideImprovement([{ ...ok, lost: 3, expected: 100 }], 0)).toMatchObject({ improve: true, reason: "problems" });
    expect(decideImprovement([{ ...ok, lost: 2, expected: 100 }], 0).improve).toBe(false);
  });

  it("adds up problems across the readings since the last improvement", () => {
    const one = { ...ok, missed: 1, expected: 40 };
    expect(decideImprovement([one], 0).improve).toBe(false);
    expect(decideImprovement([one, one], 0).improve).toBe(false);
    expect(decideImprovement([one, one, one], 0)).toMatchObject({ improve: true, reason: "problems", problems: 3, expected: 120 });
  });

  it("caps only the automatic check, at 2 a month", () => {
    const many = { ...ok, missed: 5, expected: 10 };
    expect(decideImprovement([many], 1).improve).toBe(true);
    expect(decideImprovement([many], 2)).toMatchObject({ improve: false, capped: true });
    expect(decideImprovement([{ ...many, wrong: 1 }], 2)).toMatchObject({ improve: true, reason: "feedback" });
    expect(decideImprovement([{ ...many, rating: 2 }], 5)).toMatchObject({ improve: true, reason: "rating" });
  });

  it("counts problems with nothing expected", () => {
    expect(decideImprovement([{ ...ok, lost: 1, expected: 0 }], 0).improve).toBe(true);
    expect(decideImprovement([{ ...ok, expected: 0 }], 0).improve).toBe(false);
  });

  it("reads its thresholds from server config", () => {
    expect(improveConfig({})).toEqual(DEFAULT_IMPROVE_CONFIG);
    expect(improveConfig({ IMPROVE_PROBLEM_SHARE: "0.3", IMPROVE_MIN_PROBLEMS: "5", IMPROVE_LOW_RATING: "2", IMPROVE_MONTHLY_CAP: "1" })).toEqual({
      problemShare: 0.3,
      minProblems: 5,
      lowRating: 2,
      monthlyCap: 1,
      maxWaiting: 20,
      maxPerDay: 30,
    });
    expect(improveConfig({ IMPROVE_MAX_WAITING: "5", IMPROVE_MAX_PER_DAY: "8" })).toMatchObject({ maxWaiting: 5, maxPerDay: 8 });
    expect(improveConfig({ IMPROVE_MAX_WAITING: "0", IMPROVE_MAX_PER_DAY: "1.5" })).toEqual(DEFAULT_IMPROVE_CONFIG);
    expect(improveConfig({ IMPROVE_PROBLEM_SHARE: "lots", IMPROVE_MIN_PROBLEMS: "0", IMPROVE_LOW_RATING: "9" })).toEqual(DEFAULT_IMPROVE_CONFIG);
    const strict = improveConfig({ IMPROVE_LOW_RATING: "2" });
    expect(decideImprovement([{ ...ok, rating: 3 }], 0, strict).improve).toBe(false);
  });
});

describe("parsing", () => {
  it("accepts counts only, within range", () => {
    expect(parseSignals({ wrong: 0, missed: 1, late: 0, lost: 2, expected: 9, rating: 4 })).toEqual({ wrong: 0, missed: 1, late: 0, lost: 2, expected: 9, rating: 4 });
    expect(parseSignals({ wrong: 0, missed: 1, late: 0, lost: 2, expected: 9 })?.rating).toBeNull();
    expect(parseSignals({ wrong: -1, missed: 1, late: 0, lost: 2, expected: 9 })).toBeNull();
    expect(parseSignals({ wrong: 0, missed: 1, late: 0, lost: 2, expected: 9, rating: 6 })).toBeNull();
    expect(parseCheck({ book: { id: "not-a-uuid", language: "en" }, readings: [{ id: reading(1), signals: ok }] })).toBeNull();
    expect(parseCheck({ book: { id: BOOK, language: "xx" }, readings: [{ id: reading(1), signals: ok }] })).toBeNull();
    // Every reading language the app has (stages J and K).
    for (const language of ["zh-Hant", "yue", "es", "fr", "de", "ja", "ko", "pt"]) {
      expect(parseCheck({ book: { id: BOOK, language }, readings: [{ id: reading(1), signals: ok }] })).not.toBeNull();
    }
    expect(parseCheck({ book: { id: BOOK, language: "en" }, readings: [{ id: reading(1), signals: ok }], share: true }).share).toBe(true);
    expect(parseCheck({ book: { id: BOOK, language: "en" }, readings: [{ id: reading(1), signals: ok }] }).share).toBe(false);
  });

  it("keeps uploads to what improvement needs", () => {
    const parsed = parseUpload(upload());
    expect(parsed.book.pages).toHaveLength(2);
    expect(parsed.readings[0].played[1]).toMatchObject({ soundID: "frog_croak", source: "live", late: true });
    expect(parseUpload({ ...upload(), retention: "1y" })).toBeNull();
    expect(parseUpload({ ...upload(), readings: [] })).toBeNull();
    const many = parseUpload({ ...upload(), readings: Array.from({ length: 8 }, (_, i) => ({ ...upload().readings[0], id: reading(i) })) });
    expect(many.readings).toHaveLength(5);
  });

  it("tells the model what happened, with no instructions from the book", () => {
    const message = improveMessage(parseUpload(upload()));
    expect(message).toContain("Page 1: Pip the puppy");
    expect(message).toContain('frog_croak via live "a little frog" (late)');
    expect(message).toContain('Marked wrong: p2 thunder "thunder rolled" → storm');
  });
});

describe("the improved plan", () => {
  it("applies the model's pages, checked like any page analysis, and the parent's feedback always", () => {
    const parsed = parseUpload(upload());
    const content = JSON.stringify({
      pages: [
        { page: 1, cues: [{ id: "dog_bark", trigger: "the dog barked" }, { id: "frog_croak", trigger: "a little frog" }, { id: "lion_roar", trigger: "not on the page" }] },
        // The model kept the sound marked wrong; the parent's choice wins.
        { page: 2, cues: [{ id: "rain_light", trigger: "the rain came down" }, { id: "thunder", trigger: "thunder rolled" }] },
        { page: 9, cues: [{ id: "bell", trigger: "no such page" }] },
      ],
    });
    const { pages } = improvedPlan(parsed, content, catalog);
    expect(pages[0].analysis.cues).toEqual([
      { id: "dog_bark", trigger: "the dog barked" },
      { id: "frog_croak", trigger: "a little frog" },
    ]);
    expect(pages[1].analysis.cues.map((c) => c.id)).toEqual(["rain_light", "storm"]);
  });

  it("keeps a page's background time unless the model changes it", () => {
    const body = upload();
    body.book.pages[0].ambienceSeconds = 20;
    body.book.pages[1].ambience = ["rain_light"];
    body.book.pages[1].ambienceSeconds = 30;
    const parsed = parseUpload(body);
    const content = JSON.stringify({ pages: [
      { page: 1, cues: [{ id: "dog_bark", trigger: "the dog barked" }] },
      { page: 2, cues: [], ambience: ["storm"], ambienceSeconds: 80 },
    ] });
    const { pages } = improvedPlan(parsed, content, catalog);
    expect(pages.map((p) => p.analysis.ambienceSeconds)).toEqual([20, 80]);
    expect(hashedPages(pages, "en").map((p) => p.ambienceSeconds)).toEqual([20, 80]);
  });

  it("splits a cover-only book's reading into pages", () => {
    const parsed = parseUpload({ ...upload(), book: { ...upload().book, pages: [] } });
    const content = JSON.stringify({
      pages: [
        { from: 0, cues: [{ id: "dog_bark", trigger: "the dog barked" }] },
        { from: 2, cues: [{ id: "thunder", trigger: "thunder rolled" }] },
      ],
    });
    const { pages } = improvedPlan(parsed, content, catalog);
    expect(pages.map((p) => p.number)).toEqual([1, 2]);
    expect(pages[0].text).toContain("dog barked");
    // Marked wrong without a page in a cover book holds for the whole book.
    expect(pages[1].analysis.cues).toEqual([{ id: "storm", trigger: "thunder rolled" }]);
  });

  it("finds hashed triggers again in the text, like the app does", () => {
    const words = tokens(PAGE_1, "en");
    const start = words.indexOf("dog") - 1;
    const cue = { id: "dog_bark", hash: fnv1a("the dog barked"), len: 3, pos: start / (words.length - 1) };
    expect(recoverCues([cue], PAGE_1, "en")).toEqual([{ id: "dog_bark", trigger: "the dog barked" }]);
  });
});

describe("improvement end to end", () => {
  it("keeps readings on the phone until the rule says so, then improves the book in a batch", async () => {
    const env = improveEnv();
    const headers = await session(env);

    // A good reading: nothing goes.
    let response = await post(env, "/v1/improve/check", headers, { book: { id: BOOK, language: "en" }, readings: [{ id: reading(1), signals: { ...ok, rating: 5 } }] });
    expect(await response.json()).toMatchObject({ improve: false, reason: null, version: 1 });

    // Marked wrong: send it.
    response = await post(env, "/v1/improve/check", headers, { book: { id: BOOK, language: "en" }, readings: [{ id: reading(1), signals: { ...ok, wrong: 1, expected: 4 } }] });
    expect(await response.json()).toMatchObject({ improve: true, reason: "feedback" });

    const now = new Date();
    response = await post(env, "/v1/improve/upload", headers, upload());
    expect(await response.json()).toMatchObject({ status: "queued", reason: "feedback" });
    const [job] = env.IMPROVE.rows("improve_jobs");
    expect(job.status).toBe("queued");
    expect(Date.parse(job.expires_at) - now.getTime()).toBeGreaterThan(6.9 * 86_400_000);
    expect(Date.parse(job.expires_at) - now.getTime()).toBeLessThan(7.1 * 86_400_000);
    expect(env.IMPROVE.rows("improve_books")[0]).toMatchObject({ account_id: null, plan_version: 1 });

    expect((await get(env, `/v1/improve/books/${BOOK}`, headers)).status).toBe(404);

    const api = fakeBatchAPI(() => ({
      pages: [
        { page: 1, cues: [{ id: "dog_bark", trigger: "the dog barked" }, { id: "frog_croak", trigger: "a little frog" }] },
        { page: 2, cues: [{ id: "rain_light", trigger: "the rain came down" }, { id: "storm", trigger: "thunder rolled" }] },
      ],
    }));
    vi.stubGlobal("fetch", api.fetchMock);

    // First run: submitted. Second: collected.
    let result = await handleScheduled(env);
    expect(result.submitted).toMatch(/^batch_/);
    const [batch] = [...api.batches.values()];
    expect(batch).toMatchObject({ endpoint: "/v1/responses", completion_window: "24h" });
    const line = JSON.parse([...api.files.values()][0]);
    expect(line).toMatchObject({ custom_id: `improve-${job.id}`, method: "POST", url: "/v1/responses" });
    expect(line.body.model).toBe("gpt-5.6-luna");
    expect(env.IMPROVE.rows("improve_jobs")[0].status).toBe("submitted");

    result = await handleScheduled(env);
    expect(result).toMatchObject({ done: 1, failed: 0, submitted: null });
    // Nothing of the book stays on OpenAI's side.
    expect(api.files.size).toBe(0);

    response = await get(env, `/v1/improve/books/${BOOK}`, headers);
    const plan = await response.json();
    expect(plan.version).toBe(2);
    expect(plan.changes).toEqual({ pages: 2, added: 3, removed: 1 });
    expect(plan.pages[0].fingerprint).toEqual(fingerprint(PAGE_1, "en"));
    expect(plan.pages[0].cues.map((c) => c.id)).toEqual(["dog_bark", "frog_croak"]);
    expect(plan.pages[1].cues.find((c) => c.id === "rain_light").hash).toBe(fnv1a("the rain came down"));
    // The stored plan has no text, and the upload (the book's words, what
    // was heard) is deleted as soon as it's done, whatever the retention.
    expect(env.IMPROVE.rows("improve_books")[0].plan).not.toContain("puppy");
    expect(env.IMPROVE.rows("improve_jobs")[0]).toMatchObject({ status: "done", upload: null, expires_at: null });

    // Batch tokens on the cost dashboard, at half price.
    const usage = await usageReport(env.USAGE, 1, 1_000_000);
    const improve = usage.byEndpoint.find((e) => e.endpoint === "improve-batch");
    expect(improve).toMatchObject({ model: "gpt-5.6-luna", calls: 1, promptTokens: 4000, outputTokens: 600 });
    expect(improve.cost).toBeCloseTo(estimateCost("gpt-5.6-luna", { prompt: 4000, cached: 1000, output: 600 }) / 2, 10);

    // Shared by ISBN (sharing on): the pages fill the shared plan, as hashes.
    const shared = await loadSharedBook(env.BOOKS, "9780000000002", "en");
    expect(shared.pages).toHaveLength(2);
    expect(shared.pages[0].matches).toBe(1);

    // Another device can't see it.
    expect((await get(env, `/v1/improve/books/${BOOK}`, await session(env, "simulator-2"))).status).toBe(404);
  });

  it("doesn't share without the switch or a barcode", async () => {
    const env = improveEnv();
    const headers = await session(env);
    await post(env, "/v1/improve/upload", headers, upload({ share: false }));
    vi.stubGlobal("fetch", fakeBatchAPI(() => ({ pages: [{ page: 1, cues: [{ id: "frog_croak", trigger: "a little frog" }] }] })).fetchMock);
    await handleScheduled(env);
    await handleScheduled(env);
    expect((await (await get(env, `/v1/improve/books/${BOOK}`, headers)).json()).version).toBe(2);
    expect(await loadSharedBook(env.BOOKS, "9780000000002", "en")).toBeNull();
  });

  it("stores nothing when the rule doesn't hold, and caps the automatic check at 2 a month", async () => {
    const env = improveEnv();
    const headers = await session(env);
    const quiet = { ...upload().readings[0], wrong: [], signals: { ...ok, rating: 5 } };
    let response = await post(env, "/v1/improve/upload", headers, upload({ readings: [quiet] }));
    expect(await response.json()).toEqual({ status: "kept", capped: false });
    expect(env.IMPROVE.rows("improve_jobs")).toHaveLength(0);

    const noisy = (n) => ({ ...quiet, id: reading(n), signals: { ...ok, missed: 4, expected: 10 } });
    vi.stubGlobal("fetch", fakeBatchAPI(() => ({ pages: [] })).fetchMock);
    for (const n of [2, 3]) {
      response = await post(env, "/v1/improve/upload", headers, upload({ readings: [noisy(n)] }));
      expect((await response.json()).status).toBe("queued");
      await handleScheduled(env); // submit
      await handleScheduled(env); // collect (no pages changed: tried again later)
    }
    response = await post(env, "/v1/improve/upload", headers, upload({ readings: [noisy(4)] }));
    expect(await response.json()).toEqual({ status: "kept", capped: true });
    response = await post(env, "/v1/improve/check", headers, { book: { id: BOOK, language: "en" }, readings: [{ id: reading(4), signals: noisy(4).signals }] });
    expect(await response.json()).toMatchObject({ improve: false, capped: true });
    // The parent's own feedback isn't capped.
    response = await post(env, "/v1/improve/upload", headers, upload());
    expect((await response.json()).status).toBe("queued");
  });

  it("limits a free family's improvements that aren't shared: 2 per book, 5 in all, per month", async () => {
    const env = improveEnv();
    const headers = await session(env);
    vi.stubGlobal("fetch", fakeBatchAPI(() => ({ pages: [] })).fetchMock);
    const bookId = (n) => `0B8E2C9A-1F3D-4E5A-9B6C-7D8E9F0A1B${String(n).padStart(2, "0")}`;
    const send = (n, r, more = {}) =>
      post(env, "/v1/improve/upload", headers, upload({ book: { ...upload().book, id: bookId(n), isbn: null }, readings: [{ ...upload().readings[0], id: reading(r) }], ...more }));
    const done = async () => {
      await handleScheduled(env); // submit
      await handleScheduled(env); // collect
    };

    // A book without a barcode: sharing it can't help anyone, so it's private.
    for (const r of [1, 2]) {
      expect((await (await send(1, r, { share: true })).json()).status).toBe("queued");
      await done();
    }
    // The parent's own "this isn't right" counts too.
    let result = await (await send(1, 3, { share: true })).json();
    expect(result).toMatchObject({ status: "kept", freeLimit: { perBook: 2, perMonth: 5, bookUsed: 2, monthUsed: 2 } });
    let check = await post(env, "/v1/improve/check", headers, {
      book: { id: bookId(1), language: "en" },
      readings: [{ id: reading(3), signals: { ...ok, wrong: 1 } }],
    });
    expect(await check.json()).toMatchObject({ improve: false, freeLimit: { bookUsed: 2 } });

    // Other books, until 5 in the month.
    for (const [n, r] of [[2, 4], [2, 5], [3, 6]]) {
      expect((await (await send(n, r)).json()).status).toBe("queued");
      await done();
    }
    expect(await (await send(4, 7)).json()).toMatchObject({ status: "kept", freeLimit: { monthUsed: 5 } });

    // Shared with a barcode: not limited.
    const shared = await post(env, "/v1/improve/upload", headers, upload({ book: { ...upload().book, id: bookId(5) }, share: true }));
    expect((await shared.json()).status).toBe("queued");
    // Not shared, with a barcode: limited.
    const unshared = await post(env, "/v1/improve/upload", headers, upload({ book: { ...upload().book, id: bookId(6) }, share: false }));
    expect((await unshared.json()).status).toBe("kept");

    // Next month it starts again.
    const later = new Date(Date.now() + 40 * 86_400_000);
    vi.useFakeTimers({ now: later, toFake: ["Date"] });
    try {
      const fresh = await session(env); // the same device; the old token has expired
      const response = await post(env, "/v1/improve/upload", fresh, upload({ book: { ...upload().book, id: bookId(4), isbn: null }, readings: [{ ...upload().readings[0], id: reading(8) }] }));
      expect((await response.json()).status).toBe("queued");
    } finally {
      vi.useRealTimers();
    }
  });

  it("doesn't limit a subscriber, or anyone when the free limits are off", async () => {
    const env = improveEnv({ FREE_LIMITS: "false" });
    const headers = await session(env);
    vi.stubGlobal("fetch", fakeBatchAPI(() => ({ pages: [] })).fetchMock);
    for (const r of [1, 2, 3]) {
      const response = await post(env, "/v1/improve/upload", headers, upload({ book: { ...upload().book, isbn: null }, readings: [{ ...upload().readings[0], id: reading(r) }] }));
      expect((await response.json()).status).toBe("queued");
      await handleScheduled(env);
      await handleScheduled(env);
    }
  });

  it("limits how many improvements one phone has waiting and starts a day, shared or not", async () => {
    const db = new SqliteDatabase();
    const config = { ...DEFAULT_IMPROVE_CONFIG, maxWaiting: 3, maxPerDay: 5 };
    const bookId = (n) => `0B8E2C9A-1F3D-4E5A-9B6C-7D8E9F0A1B${String(n).padStart(2, "0")}`;
    const send = (n, owner = "owner", now = new Date("2026-12-01T10:00:00Z")) =>
      storeUpload(db, owner, parseUpload(upload({ book: { ...upload().book, id: bookId(n) }, share: true })), config, now);

    for (const n of [1, 2, 3]) expect((await send(n)).status).toBe("queued");
    // A fourth book waits on the phone.
    expect(await send(4)).toMatchObject({ status: "kept", busy: true });
    // Readings of a book already waiting are still added to it.
    expect((await send(2)).status).toBe("queued");
    // Another phone isn't affected.
    expect((await send(4, "other")).status).toBe("queued");

    // Once two are done, two more fit, up to five started today.
    db.db.prepare("UPDATE improve_jobs SET status = 'done' WHERE id IN (1, 2)").run();
    expect((await send(4)).status).toBe("queued");
    expect((await send(5)).status).toBe("queued");
    db.db.prepare("UPDATE improve_jobs SET status = 'done'").run();
    expect(await send(6)).toMatchObject({ status: "kept", busy: true });
    // Tomorrow there's room again.
    expect((await send(6, "owner", new Date("2026-12-02T10:00:00Z"))).status).toBe("queued");
  });

  it("refuses an upload once the phone has used today's analysis", async () => {
    const env = improveEnv({ DAILY_TOKEN_CAP: "1000" });
    const headers = await session(env);
    const { recordUsage } = await import("../src/usage");
    await recordUsage(env.USAGE, [{ endpoint: "analyze", model: "gpt-4o-mini", usage: { prompt: 900, cached: 0, output: 200 } }], "dev:simulator-1");
    const response = await post(env, "/v1/improve/upload", headers, upload());
    expect(response.status).toBe(429);
    expect(await response.json()).toMatchObject({ code: "daily_limit" });
    // Nothing was stored.
    expect(env.IMPROVE.db.prepare("SELECT name FROM sqlite_master WHERE name = 'improve_jobs'").all()).toHaveLength(0);
  });

  it("adds readings to a book waiting for its batch even when the free improvements are used up", async () => {
    const db = new SqliteDatabase();
    const limits = { perBook: 1, perMonth: 1 };
    const first = parseUpload({ ...upload(), share: false });
    const second = parseUpload({ ...upload(), share: false, readings: [{ ...upload().readings[0], id: reading(2) }] });
    const a = await storeUpload(db, "owner", first, DEFAULT_IMPROVE_CONFIG, new Date(), limits);
    const b = await storeUpload(db, "owner", second, DEFAULT_IMPROVE_CONFIG, new Date(), limits);
    expect(a.status).toBe("queued");
    expect(b).toMatchObject({ status: "queued", job: a.job });
  });

  it("makes one job of two uploads of a book that arrive together", async () => {
    const db = new SqliteDatabase();
    const second = { ...upload(), readings: [{ ...upload().readings[0], id: reading(2) }] };
    const outcomes = await Promise.all([
      storeUpload(db, "owner", parseUpload(upload()), DEFAULT_IMPROVE_CONFIG),
      storeUpload(db, "owner", parseUpload(second), DEFAULT_IMPROVE_CONFIG),
    ]);
    expect(outcomes.every((o) => o.status === "queued")).toBe(true);
    const jobs = db.rows("improve_jobs");
    expect(jobs).toHaveLength(1);
    expect(JSON.parse(jobs[0].upload).readings).toHaveLength(2);
  });

  it("doesn't keep earlier readings longer when more are added to the same upload", async () => {
    const db = new SqliteDatabase();
    const config = DEFAULT_IMPROVE_CONFIG;
    const day0 = new Date("2026-12-01T10:00:00Z");
    const day6 = new Date("2026-12-07T10:00:00Z");
    await storeUpload(db, "owner", parseUpload(upload({ retention: "7d" })), config, day0);
    await storeUpload(db, "owner", parseUpload({ ...upload({ retention: "7d" }), readings: [{ ...upload().readings[0], id: reading(2) }] }), config, day6);
    const [job] = db.rows("improve_jobs");
    expect(JSON.parse(job.upload).readings).toHaveLength(2);
    // Due 7 days after the first reading, not after the second.
    expect(job.expires_at).toBe(new Date(day0.getTime() + 7 * 86_400_000).toISOString());
  });

  it("adds new readings to a book still waiting for its batch", async () => {
    const db = new SqliteDatabase();
    const config = DEFAULT_IMPROVE_CONFIG;
    const first = parseUpload(upload());
    const second = parseUpload({ ...upload(), readings: [{ ...upload().readings[0], id: reading(2) }] });
    const a = await storeUpload(db, "owner", first, config);
    const b = await storeUpload(db, "owner", second, config);
    expect(b.job).toBe(a.job);
    const [job] = db.rows("improve_jobs");
    expect(JSON.parse(job.upload).readings.map((r) => r.id)).toEqual([reading(1), reading(2)]);
  });

  it("deletes readings past their retention, and when asked", async () => {
    const env = improveEnv();
    const headers = await session(env);
    await post(env, "/v1/improve/upload", headers, upload({ retention: "7d" }));
    const db = env.IMPROVE;
    expect(await deleteExpired(db, new Date(Date.now() + 6 * 86_400_000))).toBe(0);
    expect(await deleteExpired(db, new Date(Date.now() + 8 * 86_400_000))).toBe(1);
    expect(db.rows("improve_jobs")[0]).toMatchObject({ upload: null, status: "expired" });

    // "forever" from an older build: 30 days, the longest there is now.
    await post(env, "/v1/improve/upload", headers, upload({ retention: "forever" }));
    expect(Date.parse(db.rows("improve_jobs")[1].expires_at) - Date.parse(db.rows("improve_jobs")[1].created_at)).toBe(30 * 86_400_000);

    // Retention changed in Settings: counted from each upload.
    let response = await post(env, "/v1/improve/retention", headers, { retention: "7d" });
    expect(await response.json()).toEqual({ updated: 1 });
    expect(Date.parse(db.rows("improve_jobs")[1].expires_at) - Date.parse(db.rows("improve_jobs")[1].created_at)).toBe(7 * 86_400_000);
    response = await post(env, "/v1/improve/retention", headers, { retention: "30d" });
    expect(await response.json()).toEqual({ updated: 1 });
    expect(Date.parse(db.rows("improve_jobs")[1].expires_at) - Date.parse(db.rows("improve_jobs")[1].created_at)).toBe(30 * 86_400_000);

    response = await post(env, "/v1/improve/forget", headers, {});
    expect(await response.json()).toEqual({ deleted: 1 });
    expect(db.rows("improve_jobs").every((j) => j.upload === null)).toBe(true);

    // The book removed from the phone: everything about it goes.
    response = await handleRequest(new Request(`https://api.test/v1/improve/books/${BOOK}`, { method: "DELETE", headers }), env);
    expect(await response.json()).toEqual({ deleted: true });
    expect(db.rows("improve_books")).toHaveLength(0);
    expect(db.rows("improve_jobs")).toHaveLength(0);
  });

  describe("batches that go wrong", () => {
    const bookId = (n) => `0B8E2C9A-1F3D-4E5A-9B6C-7D8E9F0A1B${String(n).padStart(2, "0")}`;
    async function queued(db, books) {
      for (const n of books) {
        await storeUpload(db, "owner", parseUpload(upload({ book: { ...upload().book, id: bookId(n) } })), DEFAULT_IMPROVE_CONFIG);
      }
    }
    const options = (fetcher, more = {}) => ({ apiKey: "sk-test", model: "gpt-5.6-luna", catalog, fetcher, ...more });

    it("goes on with the other batches when one can't be checked, and requeues one OpenAI lost", async () => {
      const db = new SqliteDatabase();
      const api = fakeBatchAPI(() => ({ pages: [] }));
      await queued(db, [1]);
      const lost = await submitBatch(db, options(api.fetchMock));
      await queued(db, [2]);
      const kept = await submitBatch(db, options(api.fetchMock));
      // The first batch is gone at OpenAI (a new key, say).
      const fetcher = vi.fn(async (url, init) =>
        new URL(url).pathname === `/v1/batches/${lost}` ? new Response("not found", { status: 404 }) : api.fetchMock(url, init),
      );
      const result = await collectBatches(db, options(fetcher));
      expect(result).toEqual({ done: 1, failed: 1 });
      const batches = Object.fromEntries(db.rows("improve_batches").map((b) => [b.id, b.status]));
      expect(batches).toEqual({ [lost]: "lost", [kept]: "completed" });
      // Its job is waiting again, to be sent in a later batch.
      expect(db.rows("improve_jobs").find((j) => j.batch_id === null && j.status === "queued")).toBeTruthy();

      // A batch that only fails to answer this time stays, and doesn't block.
      await queued(db, [3]);
      const flaky = await submitBatch(db, options(api.fetchMock));
      const down = vi.fn(async (url, init) =>
        new URL(url).pathname === `/v1/batches/${flaky}` ? new Response("busy", { status: 500 }) : api.fetchMock(url, init),
      );
      expect(await collectBatches(db, options(down))).toEqual({ done: 0, failed: 0 });
      expect(db.rows("improve_batches").find((b) => b.id === flaky).status).toBe("submitted");
    });

    it("deletes the uploaded file when the batch can't be created", async () => {
      const db = new SqliteDatabase();
      const api = fakeBatchAPI(() => ({ pages: [] }));
      await queued(db, [1]);
      const fetcher = vi.fn(async (url, init = {}) =>
        new URL(url).pathname === "/v1/batches" && init.method === "POST" ? new Response("no", { status: 500 }) : api.fetchMock(url, init),
      );
      await expect(submitBatch(db, options(fetcher))).rejects.toThrow();
      expect(api.files.size).toBe(0);
      expect(api.deleted).toHaveLength(1);
      expect(db.rows("improve_jobs")[0].status).toBe("queued");
    });

    it("cancels a batch it couldn't record, so the jobs aren't paid for twice", async () => {
      const db = new SqliteDatabase();
      const api = fakeBatchAPI(() => ({ pages: [] }));
      await queued(db, [1]);
      const cancelled = [];
      const fetcher = vi.fn(async (url, init = {}) => {
        const path = new URL(url).pathname;
        if (path.endsWith("/cancel")) {
          cancelled.push(path);
          return Response.json({ status: "cancelling" });
        }
        return api.fetchMock(url, init);
      });
      const failing = {
        prepare: (query) => (query.startsWith("INSERT INTO improve_batches") ? { bind: () => ({ run: async () => { throw new Error("D1 down"); } }) } : db.prepare(query)),
      };
      await expect(submitBatch(failing, options(fetcher))).rejects.toThrow("D1 down");
      expect(cancelled).toHaveLength(1);
      expect(api.files.size).toBe(0);
      expect(db.rows("improve_jobs")[0]).toMatchObject({ status: "queued", batch_id: null });
    });

    it("keeps a batch file small enough for the Worker's memory", async () => {
      const db = new SqliteDatabase();
      const api = fakeBatchAPI(() => ({ pages: [] }));
      await queued(db, [1, 2, 3]);
      const size = db.rows("improve_jobs")[0].upload.length;
      await submitBatch(db, options(api.fetchMock, { maxBytes: size * 2 + 10 }));
      expect(db.rows("improve_jobs").filter((j) => j.status === "submitted")).toHaveLength(2);
      // One job alone is sent even if it's larger than the limit.
      const big = new SqliteDatabase();
      await queued(big, [1]);
      await submitBatch(big, options(api.fetchMock, { maxBytes: 10 }));
      expect(big.rows("improve_jobs")[0].status).toBe("submitted");
    });
  });

  it("puts failed batches back in the queue, three tries at most", async () => {
    const env = improveEnv();
    const headers = await session(env);
    await post(env, "/v1/improve/upload", headers, upload());
    vi.stubGlobal("fetch", fakeBatchAPI(() => ({}), { status: "failed" }).fetchMock);
    for (let i = 0; i < 3; i++) {
      await runImprovements(env.IMPROVE, { apiKey: "k", model: "gpt-5.6-luna", catalog });
      await runImprovements(env.IMPROVE, { apiKey: "k", model: "gpt-5.6-luna", catalog });
    }
    const [job] = env.IMPROVE.rows("improve_jobs");
    expect(job.status).toBe("failed");
    expect(job.attempts).toBe(3);
    expect(job.upload).toBeNull(); // failed for good: its words go too
  });

  it("needs a session and the database", async () => {
    const env = improveEnv();
    expect((await post(env, "/v1/improve/check", {}, {})).status).toBe(401);
    const headers = await session(env);
    expect((await post(env, "/v1/improve/upload", headers, { book: { id: BOOK } })).status).toBe(400);
    const without = improveEnv({ IMPROVE: undefined });
    expect((await post(without, "/v1/improve/check", await session(without), {})).status).toBe(404);
    expect(await handleScheduled(without)).toBeNull();
  });

  it("gives a named simulator the same identity in every session", async () => {
    const env = improveEnv();
    await post(env, "/v1/improve/upload", await session(env, "simulator-9"), upload());
    vi.stubGlobal("fetch", fakeBatchAPI(() => ({ pages: [{ page: 1, cues: [{ id: "frog_croak", trigger: "a little frog" }] }] })).fetchMock);
    await handleScheduled(env);
    await handleScheduled(env);
    expect((await get(env, `/v1/improve/books/${BOOK}`, await session(env, "simulator-9"))).status).toBe(200);
  });

  it("shows on the admin report which improved books didn't get better", async () => {
    const env = improveEnv({ ADMIN_TOKEN: "admin" });
    const headers = await session(env);
    const check = (n, signals) =>
      post(env, "/v1/improve/check", headers, { book: { id: BOOK, language: "en" }, readings: [{ id: reading(n), signals }] });
    await check(1, { ...ok, missed: 2, expected: 10 });
    await post(env, "/v1/improve/upload", headers, upload());
    vi.stubGlobal("fetch", fakeBatchAPI(() => ({ pages: [{ page: 1, cues: [{ id: "frog_croak", trigger: "a little frog" }] }] })).fetchMock);
    await handleScheduled(env);
    await handleScheduled(env);
    await check(2, { ...ok, missed: 3, expected: 10 });
    const response = await get(env, "/v1/admin/improve", { Authorization: "Bearer admin" });
    const report = await response.json();
    expect(report.config).toEqual(DEFAULT_IMPROVE_CONFIG);
    expect(report.jobs).toEqual([{ reason: "feedback", status: "done", count: 1 }]);
    expect(report.notImproving).toEqual([expect.objectContaining({ version: 2, before: 0.2, after: 0.3, readings: 1 })]);
    expect((await get(env, "/v1/admin/improve", headers)).status).toBe(401);
  });
});
