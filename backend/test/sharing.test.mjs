// Plain JS so it can use node:sqlite (the worker's tsconfig has no Node types).
import { DatabaseSync } from "node:sqlite";
import { afterEach, describe, expect, it, vi } from "vitest";
import { handleRequest, handleScheduled } from "../src/index";
import { fingerprint, fnv1a, hashCues, loadSharedBook, savePage } from "../src/shared";
import {
  acceptVotes,
  applyEdit,
  contributorOf,
  DEFAULT_SHARING_CONFIG,
  mergeVotes,
  proposedEdits,
  shareImprovement,
  sharedUpdates,
  sharingConfig,
  tally,
  withdrawVotes,
} from "../src/sharing";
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

afterEach(() => vi.unstubAllGlobals());

const ISBN = "9780000000002";
// Original text, written for these tests.
const PAGE_1 = "Pip the puppy ran into the garden. The dog barked at a little frog by the pond.";
const PAGE_2 = "Then the rain came down and thunder rolled over the hill. Pip ran home.";

const cue = (id, pos, hash = fnv1a(id)) => ({ id, hash, len: 2, pos });
const none = { wrong: new Set(), chosen: new Set() };
const snapshot = (cues, elements = [], ambience = null) => ({ cues, elements, ambience });

describe("votes from an improvement", () => {
  it("turns what changed into votes, marking what the parent asked for", () => {
    const before = snapshot([cue("dog_bark", 0.4), cue("thunder", 0.7)], ["owl_hoot"], ["farm_ambience"]);
    const after = snapshot([cue("dog_bark", 0.45), cue("storm", 0.7), cue("frog_croak", 0.8)], ["owl_hoot", "duck_quack"], ["farm_ambience"]);
    const votes = proposedEdits(before, after, { wrong: new Set(["thunder"]), chosen: new Set(["storm"]) });
    expect(votes).toEqual([
      { edit: { kind: "removeCue", id: "thunder", pos: 0.7 }, feedback: true },
      { edit: { kind: "addCue", cue: cue("storm", 0.7) }, feedback: true },
      { edit: { kind: "addCue", cue: cue("frog_croak", 0.8) }, feedback: false },
      { edit: { kind: "addElement", id: "duck_quack" }, feedback: false },
    ]);
    // A new background is a vote; "keep the scene" (null) isn't.
    expect(proposedEdits(before, { ...before, ambience: ["night_ambience"] }, none)).toEqual([
      { edit: { kind: "ambience", ids: ["night_ambience"] }, feedback: false },
    ]);
    expect(proposedEdits(before, { ...before, ambience: ["storm"], ambienceSeconds: 90 }, none)).toEqual([
      { edit: { kind: "ambience", ids: ["storm"], seconds: 90 }, feedback: false },
    ]);
    expect(proposedEdits(before, { ...before, ambience: null }, none)).toEqual([]);
  });

  it("on a page rewritten from what was heard, only takes out what the parent marked wrong", () => {
    const before = snapshot([cue("dog_bark", 0.4), cue("thunder", 0.7)]);
    const after = snapshot([cue("dog_bark", 0.1, 123), cue("frog_croak", 0.5, 456)]);
    expect(proposedEdits(before, after, { wrong: new Set(["thunder"]), chosen: new Set() }, true)).toEqual([
      { edit: { kind: "removeCue", id: "thunder", pos: 0.7 }, feedback: true },
    ]);
  });

  it("a family's newer vote replaces its older one on the same thing", () => {
    const older = [
      { edit: { kind: "removeCue", id: "thunder", pos: 0.7 }, feedback: false },
      { edit: { kind: "addElement", id: "duck_quack" }, feedback: false },
    ];
    const newer = [{ edit: { kind: "addCue", cue: cue("thunder", 0.75) }, feedback: true }];
    expect(mergeVotes(older, newer)).toEqual([older[1], newer[0]]);
  });
});

describe("the sharing rule", () => {
  const add = (id, pos, feedback = false) => ({ edit: { kind: "addCue", cue: cue(id, pos) }, feedback });
  const remove = (id, pos, feedback = false) => ({ edit: { kind: "removeCue", id, pos }, feedback });
  const config = DEFAULT_SHARING_CONFIG;

  it("one family's AI change waits; a second family agreeing carries it", () => {
    const a = { contributor: "a", page: 1, votes: [add("frog_croak", 0.8)] };
    expect(tally([a], config, new Map())).toEqual([]);
    // Near enough on the page counts as the same change.
    const b = { contributor: "b", page: 1, votes: [add("frog_croak", 0.7)] };
    expect(tally([a, b], config, new Map())).toEqual([{ page: 1, edit: a.votes[0].edit, supporters: ["a", "b"], solo: false }]);
    // Not on another page, or far from it on the page.
    expect(tally([a, { ...b, page: 2 }], config, new Map())).toEqual([]);
    expect(tally([a, { ...b, votes: [add("frog_croak", 0.2)] }], config, new Map())).toEqual([]);
  });

  it("a parent's own \"that's wrong\" carries it alone, up to the cap per family and book", () => {
    const solo = new Map();
    const votes = ["thunder", "dog_bark", "owl_hoot", "rain_light"].map((id, i) => remove(id, i / 4, true));
    const accepted = tally([{ contributor: "a", page: 1, votes }], config, solo);
    expect(accepted.map((x) => x.edit.id)).toEqual(["thunder", "dog_bark", "owl_hoot"]);
    expect(accepted.every((x) => x.solo)).toBe(true);
    expect(solo.get("a")).toBe(3);
    // The cap is spent: the fourth needs another family.
    expect(tally([{ contributor: "a", page: 1, votes: [votes[3]] }], config, solo)).toEqual([]);
    const both = tally([{ contributor: "a", page: 1, votes: [votes[3]] }, { contributor: "b", page: 1, votes: [remove("rain_light", 0.8)] }], config, solo);
    expect(both).toMatchObject([{ supporters: ["a", "b"], solo: false }]);
  });

  it("families voting the other way hold a change back", () => {
    const a = { contributor: "a", page: 1, votes: [remove("thunder", 0.7, true)] };
    const b = { contributor: "b", page: 1, votes: [add("thunder", 0.72)] };
    expect(tally([a, b], config, new Map())).toEqual([]);
    // Against a parent's own feedback (2), three families are still net 1.
    const others = ["c", "d", "e"].map((contributor, i) => ({ contributor, page: 1, votes: [add("thunder", 0.68 + i / 100)] }));
    expect(tally([a, b, ...others.slice(0, 2)], config, new Map())).toEqual([]);
    expect(tally([a, b, ...others], config, new Map())).toMatchObject([{ edit: { kind: "addCue" }, supporters: ["b", "c", "d", "e"] }]);
  });

  it("is server config", () => {
    expect(sharingConfig({})).toEqual(DEFAULT_SHARING_CONFIG);
    expect(sharingConfig({ SHARE_MIN_SUPPORT: "3", SHARE_FEEDBACK_WEIGHT: "1", SHARE_SOLO_CAP: "0" })).toEqual({ minSupport: 3, feedbackWeight: 1, soloCap: 0 });
    expect(sharingConfig({ SHARE_MIN_SUPPORT: "0", SHARE_SOLO_CAP: "x" })).toEqual(DEFAULT_SHARING_CONFIG);
    // With feedback weighing 1, one parent alone can't change a shared plan.
    expect(tally([{ contributor: "a", page: 1, votes: [remove("thunder", 0.7, true)] }], sharingConfig({ SHARE_FEEDBACK_WEIGHT: "1" }), new Map())).toEqual([]);
  });

  it("applies edits once", () => {
    const plan = { cues: [cue("thunder", 0.7)], ambience: null, elements: [], arrival: null, upcoming: [] };
    expect(applyEdit(plan, { kind: "addCue", cue: cue("frog_croak", 0.2) })).toBe(true);
    expect(applyEdit(plan, { kind: "addCue", cue: cue("frog_croak", 0.3) })).toBe(false);
    expect(plan.cues.map((c) => c.id)).toEqual(["frog_croak", "thunder"]);
    expect(applyEdit(plan, { kind: "removeCue", id: "thunder", pos: 0.6 })).toBe(true);
    expect(applyEdit(plan, { kind: "removeCue", id: "thunder", pos: 0.6 })).toBe(false);
    expect(applyEdit(plan, { kind: "ambience", ids: ["rain_light"] })).toBe(true);
    expect(applyEdit(plan, { kind: "ambience", ids: ["rain_light"] })).toBe(false);
    expect(plan.ambienceSeconds).toBeNull();
    expect(applyEdit(plan, { kind: "ambience", ids: ["storm"], seconds: 90 })).toBe(true);
    expect(plan.ambienceSeconds).toBe(90);
    expect(applyEdit(plan, { kind: "addElement", id: "duck_quack" })).toBe(true);
    expect(applyEdit(plan, { kind: "removeElement", id: "duck_quack" })).toBe(true);
  });
});

/** The shared plan of the test book, as the first family left it. */
async function seedSharedBook(books) {
  await savePage(books, ISBN, "en", 1, PAGE_1, { cues: [{ id: "dog_bark", trigger: "the dog barked" }], ambience: ["farm_ambience"], upcoming: [], elements: [], arrival: null, missing: [] });
  await savePage(books, ISBN, "en", 2, PAGE_2, { cues: [{ id: "thunder", trigger: "thunder rolled" }], ambience: null, upcoming: [], elements: [], arrival: null, missing: [] });
}

const pageSnapshot = (text, cues) => snapshot(hashCues({ cues, ambience: null, upcoming: [], elements: [], arrival: null, missing: [] }, text, "en"));

describe("shared plan storage", () => {
  it("keeps votes until they carry, then changes the plan, versions it and credits the families", async () => {
    const books = new SqliteDatabase();
    await seedSharedBook(books);
    const page = (cues) => ({
      position: 1,
      fingerprint: fingerprint(PAGE_1, "en"),
      before: pageSnapshot(PAGE_1, [{ id: "dog_bark", trigger: "the dog barked" }]),
      after: pageSnapshot(PAGE_1, cues),
      removalsOnly: false,
    });
    const frog = [{ id: "dog_bark", trigger: "the dog barked" }, { id: "frog_croak", trigger: "a little frog" }];
    const a = await contributorOf("owner-a", ISBN, "en");
    const b = await contributorOf("owner-b", ISBN, "en");
    expect(a).not.toBe(await contributorOf("owner-a", "9780000000019", "en"));

    let outcome = await shareImprovement(books, { isbn: ISBN, language: "en", contributor: a, pages: [page(frog)], feedback: [] }, DEFAULT_SHARING_CONFIG);
    expect(outcome).toEqual({ votes: 1, accepted: 0, version: 1 });
    expect(await sharedUpdates(books, ISBN, "en", { contributor: a, since: 1 })).toEqual({ version: 1, families: 0, mine: { accepted: 0, pending: 1 } });

    // The same family again doesn't count twice.
    outcome = await shareImprovement(books, { isbn: ISBN, language: "en", contributor: a, pages: [page(frog)], feedback: [] }, DEFAULT_SHARING_CONFIG);
    expect(outcome.accepted).toBe(0);

    outcome = await shareImprovement(books, { isbn: ISBN, language: "en", contributor: b, pages: [page(frog)], feedback: [] }, DEFAULT_SHARING_CONFIG);
    expect(outcome).toEqual({ votes: 1, accepted: 1, version: 2 });
    const shared = await loadSharedBook(books, ISBN, "en");
    expect(shared.pages[0].cues.map((c) => c.id)).toEqual(["dog_bark", "frog_croak"]);
    expect(shared.pages[0].cues[1].hash).toBe(fnv1a("a little frog"));

    const updates = await sharedUpdates(books, ISBN, "en", { since: 1, contributor: a });
    expect(updates).toMatchObject({ version: 2, families: 2, mine: { accepted: 1, pending: 0 } });
    expect(updates.changes).toEqual([{ version: 2, page: 0, edit: { kind: "addCue", cue: shared.pages[0].cues[1] } }]);
    expect((await sharedUpdates(books, ISBN, "en", { since: 2 })).changes).toBeUndefined();
    // Votes are used up.
    expect(books.rows("shared_proposals")).toHaveLength(0);
    expect((await acceptVotes(books, ISBN, "en", DEFAULT_SHARING_CONFIG)).accepted).toBe(0);

    // No book text in anything shared.
    for (const table of ["book_pages", "shared_proposals", "shared_changes", "shared_contributors"]) {
      expect(JSON.stringify(books.rows(table))).not.toMatch(/puppy|frog by|little frog/);
    }
  });

  it("only takes votes on pages the family has", async () => {
    const books = new SqliteDatabase();
    await seedSharedBook(books);
    const other = "A duck swam across the pond on a sunny morning and quacked twice.";
    const outcome = await shareImprovement(
      books,
      {
        isbn: ISBN,
        language: "en",
        contributor: "x",
        pages: [{ position: 1, fingerprint: fingerprint(other, "en"), before: snapshot([]), after: pageSnapshot(other, [{ id: "duck_quack", trigger: "quacked twice" }]), removalsOnly: false }],
        feedback: [],
      },
      DEFAULT_SHARING_CONFIG,
    );
    expect(outcome.votes).toBe(0);
  });

  it("withdraws a family's votes not yet carried", async () => {
    const books = new SqliteDatabase();
    await seedSharedBook(books);
    const page = {
      position: 2,
      fingerprint: fingerprint(PAGE_2, "en"),
      before: pageSnapshot(PAGE_2, [{ id: "thunder", trigger: "thunder rolled" }]),
      after: pageSnapshot(PAGE_2, [{ id: "thunder", trigger: "thunder rolled" }, { id: "rain_light", trigger: "the rain came down" }]),
      removalsOnly: false,
    };
    await shareImprovement(books, { isbn: ISBN, language: "en", contributor: "x", pages: [page], feedback: [] }, DEFAULT_SHARING_CONFIG);
    expect(await withdrawVotes(books, ISBN, "en", "x")).toBe(1);
    expect((await sharedUpdates(books, ISBN, "en", { contributor: "x" })).mine).toEqual({ accepted: 0, pending: 0 });
  });
});

// MARK: - End to end, through the API and the batch

function upload({ wrong = [], rating = null, signals = {}, share = true, id = "0B8E2C9A-1F3D-4E5A-9B6C-7D8E9F0A1B2C", reading = "5D1E2F3A-4B5C-4D6E-8F70-81920A3B4C01" } = {}) {
  return {
    book: {
      id,
      language: "en",
      isbn: ISBN,
      title: "Pip in the rain",
      planVersion: 1,
      pages: [
        { number: 1, text: PAGE_1, cues: [{ id: "dog_bark", trigger: "the dog barked" }], ambience: ["farm_ambience"], elements: [], upcoming: [] },
        { number: 2, text: PAGE_2, cues: [{ id: "thunder", trigger: "thunder rolled" }], ambience: null, elements: [], upcoming: [] },
      ],
    },
    readings: [
      {
        id: reading,
        startedAt: "2026-11-29T19:00:00Z",
        signals: { wrong: wrong.length, rating, missed: 1, late: 1, lost: 0, expected: 4, ...signals },
        heard: [
          { at: 4.0, page: 1, text: "the dog barked at a little frog by the pond", fromBook: true },
          { at: 9.5, page: 2, text: "then the rain came down and thunder rolled over the hill", fromBook: true },
        ],
        played: [
          { at: 4.5, page: 1, soundID: "dog_bark", source: "page", trigger: "the dog barked" },
          { at: 5.1, page: 1, soundID: "frog_croak", source: "live", trigger: "a little frog", late: true },
          { at: 10.0, page: 2, soundID: "thunder", source: "page", trigger: "thunder rolled" },
        ],
        wrong,
        pageEvents: [],
      },
    ],
    retention: "7d",
    share,
  };
}

/** A fake OpenAI Files + Batches API answering every job with `answer`. Ids are unique across fakes. */
let n = 0;
function fakeBatchAPI(answer) {
  const files = new Map();
  const batches = new Map();
  return vi.fn(async (url, init = {}) => {
    const path = new URL(url).pathname;
    const method = init.method ?? "GET";
    if (path === "/v1/files" && method === "POST") {
      const id = `file-in-${++n}`;
      files.set(id, await init.body.get("file").text());
      return Response.json({ id });
    }
    if (path === "/v1/batches" && method === "POST") {
      const id = `batch_${++n}`;
      batches.set(id, { ...JSON.parse(init.body), status: "in_progress" });
      return Response.json({ id, status: "validating" });
    }
    const batch = path.match(/^\/v1\/batches\/(.+)$/);
    if (batch) {
      const b = batches.get(batch[1]);
      const lines = files.get(b.input_file_id).trim().split("\n").map((l) => JSON.parse(l));
      const output = lines
        .map((line) =>
          JSON.stringify({
            custom_id: line.custom_id,
            response: { status_code: 200, body: { output: [{ type: "message", content: [{ type: "output_text", text: JSON.stringify(answer) }] }] } },
          }),
        )
        .join("\n");
      const outId = `file-out-${++n}`;
      files.set(outId, output);
      return Response.json({ id: batch[1], status: "completed", output_file_id: outId });
    }
    const content = path.match(/^\/v1\/files\/(.+)\/content$/);
    if (content) return new Response(files.get(content[1]));
    if (path.startsWith("/v1/files/") && method === "DELETE") return Response.json({ deleted: true });
    return new Response("unexpected", { status: 500 });
  });
}

function sharingEnv() {
  return testEnv({ ALLOW_DEV_SESSIONS: "true", IMPROVE: new SqliteDatabase(), USAGE: new SqliteDatabase(), BOOKS: new SqliteDatabase() });
}

async function session(env, device) {
  const response = await handleRequest(new Request("https://api.test/v1/dev-session", { method: "POST", body: JSON.stringify({ device }) }), env);
  const { token } = await response.json();
  return { Authorization: `Bearer ${token}`, "Content-Type": "application/json" };
}

const post = (env, path, headers, body) => handleRequest(new Request(`https://api.test${path}`, { method: "POST", headers, body: JSON.stringify(body) }), env);
const get = async (env, path, headers) => (await handleRequest(new Request(`https://api.test${path}`, { headers }), env)).json();

/** A family uploads, and the batch improves its book as `answer` says. */
async function improve(env, headers, body, answer) {
  expect((await (await post(env, "/v1/improve/upload", headers, body)).json()).status).toBe("queued");
  vi.stubGlobal("fetch", fakeBatchAPI(answer));
  await handleScheduled(env); // submit
  expect((await handleScheduled(env)).done).toBe(1); // collect
}

const frogAnswer = { pages: [{ page: 1, cues: [{ id: "dog_bark", trigger: "the dog barked" }, { id: "frog_croak", trigger: "a little frog" }] }] };

describe("sharing improvements end to end", () => {
  it("a parent's \"that's wrong\" changes the shared plan; an AI-only change waits for a second family", async () => {
    const env = sharingEnv();
    await seedSharedBook(env.BOOKS);
    const a = await session(env, "family-a");
    const b = await session(env, "family-b");
    const c = await session(env, "family-c");

    // Family A: thunder was wrong, storm instead; the batch also adds the frog.
    const wrong = [{ at: 11, page: 2, soundID: "thunder", trigger: "thunder rolled", replacement: "storm" }];
    await improve(env, a, upload({ wrong }), frogAnswer);
    let shared = await get(env, `/v1/books/${ISBN}?language=en&since=1`, c);
    expect(shared.pages[1].cues.map((x) => x.id)).toEqual(["storm"]);
    expect(shared.pages[0].cues.map((x) => x.id)).toEqual(["dog_bark"]);
    expect(shared).toMatchObject({ version: 2, families: 1, mine: { accepted: 0, pending: 0 } });
    expect(shared.changes.map((x) => [x.version, x.page, x.edit.kind])).toEqual([[2, 1, "removeCue"], [2, 1, "addCue"]]);
    expect(await get(env, `/v1/books/${ISBN}?language=en`, a)).toMatchObject({ version: 2, mine: { accepted: 2, pending: 1 } });
    expect((await get(env, `/v1/books/${ISBN}?language=en`, a)).changes).toBeUndefined();

    // Family B, rating 2 and nothing marked: its batch adds the frog too.
    await improve(env, b, upload({ rating: 2, id: "1B8E2C9A-1F3D-4E5A-9B6C-7D8E9F0A1B2C" }), frogAnswer);
    shared = await get(env, `/v1/books/${ISBN}?language=en&since=2`, c);
    expect(shared.pages[0].cues.map((x) => x.id)).toEqual(["dog_bark", "frog_croak"]);
    expect(shared).toMatchObject({ version: 3, families: 2 });
    expect(shared.changes).toEqual([{ version: 3, page: 0, edit: { kind: "addCue", cue: shared.pages[0].cues[1] } }]);
    expect(await get(env, `/v1/books/${ISBN}?language=en`, a)).toMatchObject({ mine: { accepted: 3, pending: 0 } });
    expect(await get(env, `/v1/books/${ISBN}?language=en`, b)).toMatchObject({ mine: { accepted: 1, pending: 0 } });

    // Families are hashed per book: nothing in the shared tables is a device.
    const owners = env.IMPROVE.rows("improve_books").map((r) => r.owner);
    expect(JSON.stringify(env.BOOKS.rows("shared_contributors"))).not.toMatch(new RegExp(owners.join("|")));
  });

  it("one family marking everything wrong changes at most three things", async () => {
    const env = sharingEnv();
    await seedSharedBook(env.BOOKS);
    await savePage(env.BOOKS, ISBN, "en", 3, "The owl hooted, the bell rang and the duck said quack.", {
      cues: [{ id: "owl_hoot", trigger: "owl hooted" }, { id: "bell", trigger: "bell rang" }, { id: "duck_quack", trigger: "said quack" }],
      ambience: null, upcoming: [], elements: [], arrival: null, missing: [],
    });
    const body = upload({});
    body.book.pages.push({
      number: 3,
      text: "The owl hooted, the bell rang and the duck said quack.",
      cues: [{ id: "owl_hoot", trigger: "owl hooted" }, { id: "bell", trigger: "bell rang" }, { id: "duck_quack", trigger: "said quack" }],
      ambience: null, elements: [], upcoming: [],
    });
    const marks = [["dog_bark", 1], ["thunder", 2], ["owl_hoot", 3], ["bell", 3], ["duck_quack", 3]];
    body.readings[0].wrong = marks.map(([soundID, page], i) => ({ at: i, page, soundID, trigger: null, replacement: null }));
    body.readings[0].signals.wrong = marks.length;
    await improve(env, await session(env, "vandal"), body, { pages: [] });
    const shared = await loadSharedBook(env.BOOKS, ISBN, "en");
    const left = shared.pages.flatMap((p) => p.cues.map((x) => x.id));
    expect(left).toHaveLength(2);
    const updates = await sharedUpdates(env.BOOKS, ISBN, "en", { since: 1 });
    expect(updates.changes).toHaveLength(3);
  });

  it("turning sharing off withdraws votes and keeps waiting improvements to the family", async () => {
    const env = sharingEnv();
    await seedSharedBook(env.BOOKS);
    const a = await session(env, "family-a");
    await improve(env, a, upload({ rating: 1 }), frogAnswer);
    expect(await get(env, `/v1/books/${ISBN}?language=en`, a)).toMatchObject({ mine: { accepted: 0, pending: 1 } });

    // Another improvement waiting for its batch when the switch goes off.
    expect((await (await post(env, "/v1/improve/upload", a, upload({ rating: 2, reading: "5D1E2F3A-4B5C-4D6E-8F70-81920A3B4C02" }))).json()).status).toBe("queued");
    const response = await post(env, "/v1/improve/share", a, { share: false });
    expect(await response.json()).toEqual({ jobs: 1, withdrawn: 1 });
    expect(await get(env, `/v1/books/${ISBN}?language=en`, a)).toMatchObject({ mine: { accepted: 0, pending: 0 } });
    vi.stubGlobal("fetch", fakeBatchAPI({ pages: [{ page: 2, cues: [{ id: "thunder", trigger: "thunder rolled" }, { id: "rain_light", trigger: "the rain came down" }] }] }));
    await handleScheduled(env);
    await handleScheduled(env);
    expect(env.BOOKS.rows("shared_proposals")).toHaveLength(0);
    expect((await post(env, "/v1/improve/share", a, { share: "no" })).status).toBe(400);
  });

  it("removing the book withdraws its votes", async () => {
    const env = sharingEnv();
    await seedSharedBook(env.BOOKS);
    const a = await session(env, "family-a");
    await improve(env, a, upload({ rating: 1 }), frogAnswer);
    expect(env.BOOKS.rows("shared_proposals")).toHaveLength(1);
    const response = await handleRequest(new Request(`https://api.test/v1/improve/books/0B8E2C9A-1F3D-4E5A-9B6C-7D8E9F0A1B2C`, { method: "DELETE", headers: a }), env);
    expect(await response.json()).toEqual({ deleted: true });
    expect(env.BOOKS.rows("shared_proposals")).toHaveLength(0);
  });

  it("credits a family whose improvement filled pages the shared plan lacked", async () => {
    const env = sharingEnv();
    await savePage(env.BOOKS, ISBN, "en", 1, PAGE_1, { cues: [{ id: "dog_bark", trigger: "the dog barked" }], ambience: null, upcoming: [], elements: [], arrival: null, missing: [] });
    const a = await session(env, "family-a");
    await improve(env, a, upload({ rating: 1 }), { pages: [{ page: 2, cues: [{ id: "storm", trigger: "thunder rolled" }] }] });
    const shared = await get(env, `/v1/books/${ISBN}?language=en`, a);
    expect(shared.pages).toHaveLength(2);
    expect(shared).toMatchObject({ version: 1, families: 1, mine: { accepted: 1, pending: 0 } });
  });
});
