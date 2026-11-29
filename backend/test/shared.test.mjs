// Plain JS so it can use node:sqlite (the worker's tsconfig has no Node types).
import { DatabaseSync } from "node:sqlite";
import { afterEach, describe, expect, it, vi } from "vitest";
import { handleRequest } from "../src/index";
import { fingerprint, fnv1a, hashCues, isValidISBN, loadSharedBook, planLanguage, saveOverview, savePage, similarity, tokens } from "../src/shared";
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
  dump() {
    return this.db.prepare("SELECT * FROM book_pages").all().map((r) => ({ ...r }));
  }
}

const page = "The wolf howled at the moon.\nThen he knocked on the door, knock knock!";
const analysis = {
  cues: [
    { id: "wolf_howl", trigger: "The wolf howled" },
    { id: "door_knock", trigger: "knock knock" },
  ],
  ambience: ["night_ambience"],
  upcoming: [],
  elements: ["owl_hoot"],
  arrival: null,
  missing: [],
};

describe("hashing, the same as the app", () => {
  it("tokenizes and hashes like PlanHash.swift", () => {
    // The same vectors are checked in PlanHashTests.swift.
    expect(fnv1a("")).toBe(0x811c9dc5);
    expect(fnv1a("the wolf")).toBe(fnv1a("the wolf"));
    expect(fnv1a("the wolf").toString(16)).toBe("8d8f5084");
    expect(fnv1a("小 狗 叫").toString(16)).toBe("4cd7cceb");
    expect(tokens("Don’t STOP, Mr. Fox!", "en")).toEqual(["dont", "stop", "mr", "fox"]);
    expect(tokens("小狗，汪汪叫。", "zh")).toEqual(["小", "狗", "汪", "汪", "叫"]);
    expect(tokens("小貓，喵喵叫。", "zh-Hant")).toEqual(["小", "貓", "喵", "喵", "叫"]);
    expect(fnv1a("小 貓 叫").toString(16)).toBe("40acbd23");
    expect(fingerprint("佢見到一隻狗仔", "zh-Hant")).toHaveLength(5); // 3-character runs, like zh
  });

  it("keeps Traditional plans apart from Simplified ones, shared by Mandarin and Cantonese readers", () => {
    expect(planLanguage("en")).toBe("en");
    expect(planLanguage("zh")).toBe("zh");
    expect(planLanguage("zh-Hant")).toBe("zh-Hant");
    expect(planLanguage("yue")).toBe("zh-Hant");
    for (const unknown of ["fr", "zh-Hans", "", null, undefined, 3, "toString", "__proto__"]) expect(planLanguage(unknown)).toBeNull();
  });

  it("fingerprints match across small OCR differences", () => {
    const a = fingerprint(page, "en");
    const b = fingerprint("The wolf howled at the moon. Then he knocked on the d0or, knock knock", "en");
    const other = fingerprint("A duck swam across the pond on a sunny morning.", "en");
    expect(similarity(a, b)).toBeGreaterThan(0.6);
    expect(similarity(a, other)).toBeLessThan(0.2);
  });

  it("keeps cue phrases only as hashes with their place on the page", () => {
    const cues = hashCues(analysis, page, "en");
    expect(cues).toEqual([
      { id: "wolf_howl", hash: fnv1a("the wolf howled"), len: 3, pos: 0 },
      { id: "door_knock", hash: fnv1a("knock knock"), len: 2, pos: 0.92 },
    ]);
    expect(JSON.stringify(cues)).not.toMatch(/wolf howled|knock knock/);
  });

  it("checks ISBNs", () => {
    expect(isValidISBN("9780306406157")).toBe(true);
    expect(isValidISBN("9780306406158")).toBe(false);
    expect(isValidISBN("1234567890123")).toBe(false);
  });
});

describe("shared plans", () => {
  it("stores pages without text, matches a second family's page, and fills gaps", async () => {
    const db = new SqliteDatabase();
    const isbn = "9780306406157";
    expect(await loadSharedBook(db, isbn, "en")).toBeNull();

    expect(await savePage(db, isbn, "en", 1, page, analysis)).toBe("added");
    expect(await savePage(db, isbn, "en", 2, "", { ...analysis, cues: [], arrival: "wolf_howl" })).toBe("added");
    await saveOverview(db, isbn, "en", { brief: "Characters: wolf (wolf_howl).", sounds: ["wolf_howl"] });
    await saveOverview(db, isbn, "en", { brief: "later", sounds: [] });

    // Another family: same page with OCR noise, numbered differently.
    expect(await savePage(db, isbn, "en", 3, "The wolf howled at the moon. Then he knocked on the door knock knock", analysis)).toBe("matched");
    expect(await savePage(db, isbn, "en", 2, "", analysis)).toBe("matched");
    // A page the first family missed.
    expect(await savePage(db, isbn, "en", 3, "In the morning the birds began to sing.", analysis)).toBe("added");

    const book = await loadSharedBook(db, isbn, "en");
    expect(book.overview).toEqual({ brief: "Characters: wolf (wolf_howl).", sounds: ["wolf_howl"] });
    expect(book.pages.map((p) => [p.position, p.hasText, p.matches])).toEqual([[1, true, 2], [2, false, 2], [3, true, 1]]);
    expect(book.pages[1].arrival).toBe("wolf_howl");
    expect(book.pages[0].cues[0]).toEqual({ id: "wolf_howl", hash: fnv1a("the wolf howled"), len: 3, pos: 0 });
    expect(await loadSharedBook(db, isbn, "zh")).toBeNull();

    const stored = JSON.stringify(db.dump());
    for (const words of ["wolf howled", "moon", "knocked", "birds began"]) expect(stored).not.toContain(words);
  });
});

describe("routes", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("analyzes a page into the shared plan and serves it by ISBN", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => new Response(JSON.stringify({ choices: [{ message: { content: JSON.stringify({ cues: [{ id: "owl_hoot", trigger: "an owl hooted" }] }) } }] }))),
    );
    const env = testEnv({ ALLOW_DEV_SESSIONS: "true", BOOKS: new SqliteDatabase() });
    const { token } = await (await handleRequest(new Request("https://api.test/v1/dev-session", { method: "POST" }), env)).json();
    const auth = { Authorization: `Bearer ${token}`, "Content-Type": "application/json" };
    const get = (path) => handleRequest(new Request(`https://api.test${path}`, { headers: auth }), env);
    const post = (path, body) => handleRequest(new Request(`https://api.test${path}`, { method: "POST", headers: auth, body: JSON.stringify(body) }), env);

    expect((await get("/v1/books/9780306406157?language=en")).status).toBe(404);
    expect((await get("/v1/books/9780306406158?language=en")).status).toBe(400);
    expect((await post("/v1/books/9780306406157/pages", { text: "x", language: "en" })).status).toBe(400); // no page number

    const response = await post("/v1/books/9780306406157/pages", { text: "At night an owl hooted in the tree.", language: "en", pageNumber: 1 });
    expect(response.status).toBe(200);
    expect((await response.json()).cues).toEqual([{ id: "owl_hoot", trigger: "an owl hooted" }]);

    const shared = await get("/v1/books/9780306406157?language=en");
    expect(shared.status).toBe(200);
    const book = await shared.json();
    expect(book.pages).toHaveLength(1);
    expect(book.pages[0].cues).toEqual([{ id: "owl_hoot", hash: fnv1a("an owl hooted"), len: 3, pos: 0.29 }]);
    expect(JSON.stringify(book)).not.toContain("owl hooted");
  });

  it("serves a Cantonese reader's Traditional page to a Mandarin reader of the same edition, not to a Simplified one", async () => {
    // An original sentence, not from a book.
    const text = "夜晚，貓頭鷹喺樹上面咕咕叫。";
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => new Response(JSON.stringify({ choices: [{ message: { content: JSON.stringify({ cues: [{ id: "owl_hoot", trigger: "貓頭鷹喺樹上" }] }) } }] }))),
    );
    const db = new SqliteDatabase();
    const env = testEnv({ ALLOW_DEV_SESSIONS: "true", BOOKS: db });
    const { token } = await (await handleRequest(new Request("https://api.test/v1/dev-session", { method: "POST" }), env)).json();
    const auth = { Authorization: `Bearer ${token}`, "Content-Type": "application/json" };
    const get = (path) => handleRequest(new Request(`https://api.test${path}`, { headers: auth }), env);
    const post = (path, body) => handleRequest(new Request(`https://api.test${path}`, { method: "POST", headers: auth, body: JSON.stringify(body) }), env);

    const response = await post("/v1/books/9780306406157/pages", { text, language: "yue", pageNumber: 1 });
    expect(response.status).toBe(200);
    expect((await response.json()).cues).toEqual([{ id: "owl_hoot", trigger: "貓頭鷹喺樹上" }]);

    const book = await (await get("/v1/books/9780306406157?language=zh-Hant")).json();
    expect(book.pages[0].cues).toEqual([{ id: "owl_hoot", hash: fnv1a("貓 頭 鷹 喺 樹 上"), len: 6, pos: 0.18 }]);
    expect((await get("/v1/books/9780306406157?language=zh")).status).toBe(404);
    expect((await get("/v1/books/9780306406157?language=fr")).status).toBe(400);
    expect(JSON.stringify(db.dump())).not.toContain("貓頭鷹");
  });
});
