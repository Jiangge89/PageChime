// Plain JS so it can use node:sqlite (the worker's tsconfig has no Node types).
import { DatabaseSync } from "node:sqlite";
import { afterEach, describe, expect, it, vi } from "vitest";
import { handleRequest } from "../src/index";
import { fingerprint, fnv1a, hashCues, isValidISBN, loadSharedBook, MAX_PAGES_PER_CONTRIBUTOR, planLanguage, saveOverview, savePage, similarity, tokens } from "../src/shared";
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
    for (const unknown of ["it", "ar", "zh-Hans", "es-MX", "", null, undefined, 3, "toString", "__proto__"]) expect(planLanguage(unknown)).toBeNull();
  });

  it("keeps a plan per new reading language", () => {
    for (const code of ["es", "fr", "de", "ja", "ko", "pt"]) expect(planLanguage(code)).toBe(code);
  });

  // Original sentences, not from any book. The same vectors are checked in
  // MoreLanguagesTests.swift, so the app and the server hash alike.
  it("tokenizes each new language like PlanHash.swift", () => {
    expect(tokens("¡El lobo aulló bajo la luna! Después, llamaron.", "es")).toEqual(["el", "lobo", "aullo", "bajo", "la", "luna", "despues", "llamaron"]);
    expect(tokens("Le loup a hurlé ; puis l’oiseau chanta près de la forêt.", "fr")).toEqual([
      "le", "loup", "a", "hurle", "puis", "loiseau", "chanta", "pres", "de", "la", "foret",
    ]);
    expect(tokens("Der Bär brummte. Draußen läuteten die Glocken!", "de")).toEqual(["der", "bar", "brummte", "draußen", "lauteten", "die", "glocken"]);
    expect(tokens("O cão latiu; a galinha cacarejou no quintal.", "pt")).toEqual(["o", "cao", "latiu", "a", "galinha", "cacarejou", "no", "quintal"]);
    expect(tokens("犬がワンワン、ＡＢＣのｶﾞｯｺｳ。", "ja")).toEqual(["犬", "が", "ワ", "ン", "ワ", "ン", "a", "b", "c", "の", "ガ", "ッ", "コ", "ウ"]);
    expect(tokens("강아지가 멍멍 짖었어요. 고양이는 야옹!", "ko")).toEqual(["강아지가", "멍멍", "짖었어요", "고양이는", "야옹"]);
    // Accents are kept in English, as before, so shared English plans keep their hashes.
    expect(tokens("Café", "en")).toEqual(["café"]);
    expect(fnv1a("lobo aullo").toString(16)).toBe("c29d4a64");
    expect(fnv1a("犬 が ワ").toString(16)).toBe("61375ff");
    expect(fnv1a("강아지가 멍멍").toString(16)).toBe("a95a9da");
  });

  it("fingerprints Japanese by characters and Korean by word pairs", () => {
    expect(fingerprint("犬がほえた", "ja")).toHaveLength(3);
    expect(fingerprint("강아지가 멍멍 짖었어요", "ko")).toHaveLength(2);
  });

  it("matches a page whether or not the photo kept its accents", () => {
    const printed = fingerprint("El lobo aulló bajo la luna. Después llamaron a la puerta, toc toc.", "es");
    const photographed = fingerprint("El lobo aullo bajo la luna. Despues llamaron a la puerta, toc toc", "es");
    expect(similarity(printed, photographed)).toBe(1);
    const full = fingerprint("ＡＢＣのうたをうたった。", "ja");
    expect(similarity(full, fingerprint("ABCのうたをうたった", "ja"))).toBe(1);
  });

  it("finds a cue's phrase again in each script", () => {
    const es = hashCues({ ...analysis, cues: [{ id: "wolf_howl", trigger: "el lobo aulló" }] }, "Por la noche el lobo aullo.", "es");
    expect(es).toEqual([{ id: "wolf_howl", hash: fnv1a("el lobo aullo"), len: 3, pos: 0.6 }]);
    const ja = hashCues({ ...analysis, cues: [{ id: "dog_bark", trigger: "ワンワン" }] }, "犬がワンワン。", "ja");
    expect(ja).toEqual([{ id: "dog_bark", hash: fnv1a("ワ ン ワ ン"), len: 4, pos: 0.4 }]);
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

/** Page text that no other page resembles: words made of letters only. */
function uniquePage(n) {
  const word = (k) => {
    let w = "";
    do {
      w = String.fromCharCode(97 + (k % 26)) + w;
      k = Math.floor(k / 26);
    } while (k > 0);
    return w;
  };
  return ["x", "y", "z", "q", "v"].map((s) => `${word(n)}${s}`).join(" ") + " went home.";
}

describe("shared plans against one phone filling a book", () => {
  const isbn = "9780306406157";

  it("adds at most 60 new pages a book from one phone", async () => {
    const db = new SqliteDatabase();
    for (let n = 0; n < MAX_PAGES_PER_CONTRIBUTOR; n++) {
      expect(await savePage(db, isbn, "en", n + 1, uniquePage(n), analysis, new Date(), true, "phone-a")).toBe("added");
    }
    expect(await savePage(db, isbn, "en", 61, uniquePage(1000), analysis, new Date(), true, "phone-a")).toBe("matched");
    expect(await savePage(db, isbn, "en", 61, uniquePage(1000), analysis, new Date(), true, "phone-b")).toBe("added");
  });

  it("lets a page only one family had make room when the book is full, and keeps confirmed ones", async () => {
    const db = new SqliteDatabase();
    for (let n = 0; n < 80; n++) {
      await savePage(db, isbn, "en", n + 1, uniquePage(n), analysis, new Date(), true, n < 40 ? "junk-1" : "junk-2");
    }
    // A real family confirms page 0, then adds a page nobody had.
    expect(await savePage(db, isbn, "en", 1, uniquePage(0), analysis, new Date(), true, "family")).toBe("matched");
    expect(await savePage(db, isbn, "en", 81, PAGE_TEXT_REAL, analysis, new Date(), true, "family")).toBe("added");
    const book = await loadSharedBook(db, isbn, "en");
    expect(book.pages).toHaveLength(80);
    expect(book.pages.some((p) => p.matches === 2)).toBe(true);
    // The confirmed page stayed; the oldest unconfirmed one (page 2) went.
    expect(book.pages.map((p) => p.position)).not.toContain(2);
    expect(book.pages.map((p) => p.position)).toContain(1);
  });
});

const PAGE_TEXT_REAL = "In the morning the little owl woke up and flew over the quiet forest.";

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
    expect((await get("/v1/books/9780306406157?language=fr")).status).toBe(404); // a language with no plan for it yet
    expect((await get("/v1/books/9780306406157?language=it")).status).toBe(400);
    expect(JSON.stringify(db.dump())).not.toContain("貓頭鷹");
  });
});
