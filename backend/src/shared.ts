/**
 * Shared book plans: once one family has photographed a book with a barcode,
 * its sound plan is kept here by ISBN, so the next family photographing the
 * same edition gets it ready-made, and only pages that don't match are
 * analyzed again (and filled in).
 *
 * The book's text is never stored. Each page is kept as:
 *   - a fingerprint: 32-bit hashes of its word pairs (Chinese: 3-character
 *     runs), to tell whether another family's photo is the same page;
 *   - its sound plan, with each cue's trigger phrase as a hash plus its
 *     length and rough position, so a family with the page's text can find
 *     the phrase again, and nobody can read it back.
 * Hashes aren't encryption: someone holding the text could test guesses.
 * But nothing stored here can be read as the book.
 */
import type { PageAnalysis } from "./page";

export const PLAN_VERSION = 1;
const MAX_FINGERPRINT = 600;
const MAX_SHARED_PAGES = 80;
/**
 * New pages one phone may add to one book's shared plan: more than any
 * picture book has, so a phone can't fill a popular book with junk.
 */
export const MAX_PAGES_PER_CONTRIBUTOR = 60;

/**
 * The written language a plan is kept under. Plans are matched by hashes of
 * the page's own characters, so Simplified and Traditional editions never
 * share one; Mandarin and Cantonese readers of a Traditional book do, since
 * they photograph the same text.
 */
export type BookLanguage = "en" | "zh" | "zh-Hant" | "es" | "fr" | "de" | "ja" | "ko" | "pt";

/** Reading languages the app sends (ReadingLanguage.swift) and the plan each one uses. */
const PLAN_LANGUAGES: Record<string, BookLanguage> = {
  en: "en",
  zh: "zh",
  "zh-Hant": "zh-Hant",
  yue: "zh-Hant",
  es: "es",
  fr: "fr",
  de: "de",
  ja: "ja",
  ko: "ko",
  pt: "pt",
};

/** Languages written without spaces, read character by character. */
const CHARACTER_LANGUAGES = new Set<BookLanguage>(["zh", "zh-Hant", "ja"]);

/**
 * Accents are dropped before comparing (canción, cancion): photos and speech
 * don't always agree on them. English keeps the rule it started with, so
 * plans already shared keep their hashes.
 */
const ACCENT_FOLDING = new Set<BookLanguage>(["es", "fr", "de", "pt"]);

/** Full-width letters and digits, and half-width kana, made ordinary (NFKC). */
const WIDTH_FOLDING = new Set<BookLanguage>(["ja"]);

/** Text folded the way each language compares it (PlanHash.fold in the app). */
export function fold(text: string, language: BookLanguage): string {
  let result = text;
  if (WIDTH_FOLDING.has(language)) result = result.normalize("NFKC");
  if (ACCENT_FOLDING.has(language)) result = stripMarks(result);
  return result;
}

/** Without combining marks (nonspacing), recomposed. */
export function stripMarks(text: string): string {
  return text.normalize("NFD").replace(/\p{Mn}/gu, "").normalize("NFC");
}

/** The plan language for a reading language from a request, or null if it's unknown. */
export function planLanguage(value: unknown): BookLanguage | null {
  return typeof value === "string" && Object.hasOwn(PLAN_LANGUAGES, value) ? PLAN_LANGUAGES[value] : null;
}

/** Subset of a D1 database we use. */
export interface BookDatabase {
  prepare(query: string): BookStatement;
}

export interface BookStatement {
  bind(...values: unknown[]): BookStatement;
  run(): Promise<{ meta: { changes?: number } }>;
  all<T = Record<string, unknown>>(): Promise<{ results: T[] }>;
}

export interface SharedCue {
  id: string;
  /** FNV-1a of the trigger's words joined by spaces. */
  hash: number;
  /** Words (Chinese: characters) in the trigger. */
  len: number;
  /** Where on the page it starts, 0...1. */
  pos: number;
}

export interface SharedPage {
  position: number;
  fingerprint: number[];
  hasText: boolean;
  cues: SharedCue[];
  ambience: string[] | null;
  /** How long the page's ambience plays; missing in plans from before it was judged. */
  ambienceSeconds?: number | null;
  elements: string[];
  arrival: string | null;
  upcoming: string[];
  /** Families whose photo of this page matched it. */
  matches: number;
}

export interface SharedBook {
  isbn: string;
  language: BookLanguage;
  overview: { brief: string; sounds: string[] } | null;
  pages: SharedPage[];
}

// MARK: - Text, the same way the app does it (PlanHash.swift)

/** Words (Chinese and Japanese: characters), folded, lowercased, letters and digits only. */
export function tokens(text: string, language: BookLanguage): string[] {
  const lower = fold(text, language).toLowerCase();
  if (CHARACTER_LANGUAGES.has(language)) return [...lower].filter((c) => /[\p{L}\p{N}]/u.test(c));
  return lower
    .replace(/’/g, "'")
    .split(/[^\p{L}\p{N}']+/u)
    .map((w) => w.replace(/'/g, ""))
    .filter((w) => w.length > 0);
}

/** 32-bit FNV-1a of the UTF-8 bytes. */
export function fnv1a(text: string): number {
  let hash = 0x811c9dc5;
  for (const byte of new TextEncoder().encode(text)) {
    hash ^= byte;
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return hash >>> 0;
}

export function gramSize(language: BookLanguage): number {
  return CHARACTER_LANGUAGES.has(language) ? 3 : 2;
}

/** Sorted, distinct hashes of the page's word pairs (Chinese: 3-character runs). */
export function fingerprint(text: string, language: BookLanguage): number[] {
  const words = tokens(text, language);
  const n = gramSize(language);
  const hashes = new Set<number>();
  for (let i = 0; i + n <= words.length; i++) hashes.add(fnv1a(words.slice(i, i + n).join(" ")));
  return [...hashes].sort((a, b) => a - b).slice(0, MAX_FINGERPRINT);
}

/** Share of the smaller fingerprint found in the other. */
export function similarity(a: number[], b: number[]): number {
  if (a.length === 0 || b.length === 0) return 0;
  const set = new Set(a);
  const shared = b.filter((h) => set.has(h)).length;
  return shared / Math.min(a.length, b.length);
}

export const SAME_PAGE = 0.6;

/** The page's cues with their phrases hashed. */
export function hashCues(analysis: PageAnalysis, text: string, language: BookLanguage): SharedCue[] {
  const words = tokens(text, language);
  return analysis.cues.flatMap((cue) => {
    const phrase = tokens(cue.trigger, language);
    if (phrase.length === 0) return [];
    const joined = phrase.join(" ");
    let start = -1;
    for (let i = 0; i + phrase.length <= words.length; i++) {
      if (words.slice(i, i + phrase.length).join(" ") === joined) {
        start = i;
        break;
      }
    }
    // Trigger phrases are checked against the page; one that spans OCR
    // noise may not tokenize the same way, and can't be found again.
    if (start < 0) return [];
    const pos = words.length > 1 ? Math.round((start / (words.length - 1)) * 100) / 100 : 0;
    return [{ id: cue.id, hash: fnv1a(joined), len: phrase.length, pos }];
  });
}

export function isValidISBN(isbn: string): boolean {
  if (!/^97[89]\d{10}$/.test(isbn)) return false;
  const digits = [...isbn].map(Number);
  const sum = digits.slice(0, 12).reduce((total, d, i) => total + d * (i % 2 === 0 ? 1 : 3), 0);
  return (10 - (sum % 10)) % 10 === digits[12];
}

// MARK: - Storage

const SCHEMA = [
  `CREATE TABLE IF NOT EXISTS books (
    isbn TEXT NOT NULL,
    language TEXT NOT NULL,
    overview TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    PRIMARY KEY (isbn, language)
  )`,
  `CREATE TABLE IF NOT EXISTS book_pages (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    isbn TEXT NOT NULL,
    language TEXT NOT NULL,
    position INTEGER NOT NULL,
    has_text INTEGER NOT NULL,
    fingerprint TEXT NOT NULL,
    plan TEXT NOT NULL,
    matches INTEGER NOT NULL,
    plan_version INTEGER NOT NULL,
    created_at TEXT NOT NULL
  )`,
  `CREATE INDEX IF NOT EXISTS book_pages_book ON book_pages (isbn, language)`,
  // New pages each phone (a hash, like everywhere else) added to a book.
  `CREATE TABLE IF NOT EXISTS book_page_contributions (
    isbn TEXT NOT NULL,
    language TEXT NOT NULL,
    contributor TEXT NOT NULL,
    pages INTEGER NOT NULL,
    PRIMARY KEY (isbn, language, contributor)
  )`,
];

const schemaReady = new WeakMap<BookDatabase, Promise<void>>();

export function ensureSchema(db: BookDatabase): Promise<void> {
  let ready = schemaReady.get(db);
  if (!ready) {
    ready = (async () => {
      for (const statement of SCHEMA) await db.prepare(statement).run();
    })();
    ready.catch(() => schemaReady.delete(db));
    schemaReady.set(db, ready);
  }
  return ready;
}

export interface PageRow {
  id: number;
  position: number;
  has_text: number;
  fingerprint: string;
  plan: string;
  matches: number;
}

export type StoredPlan = Pick<SharedPage, "cues" | "ambience" | "ambienceSeconds" | "elements" | "arrival" | "upcoming">;

export async function pageRows(db: BookDatabase, isbn: string, language: BookLanguage): Promise<PageRow[]> {
  const { results } = await db
    .prepare(
      `SELECT id, position, has_text, fingerprint, plan, matches FROM book_pages
       WHERE isbn = ?1 AND language = ?2 AND plan_version = ?3 ORDER BY position, id LIMIT ${MAX_SHARED_PAGES}`,
    )
    .bind(isbn, language, PLAN_VERSION)
    .all<PageRow>();
  return results;
}

export async function loadSharedBook(db: BookDatabase, isbn: string, language: BookLanguage): Promise<SharedBook | null> {
  await ensureSchema(db);
  const rows = await pageRows(db, isbn, language);
  if (rows.length === 0) return null;
  const { results } = await db
    .prepare("SELECT overview FROM books WHERE isbn = ?1 AND language = ?2")
    .bind(isbn, language)
    .all<{ overview: string | null }>();
  const overview = results[0]?.overview ? (JSON.parse(results[0].overview) as SharedBook["overview"]) : null;
  return {
    isbn,
    language,
    overview,
    pages: rows.map((row) => ({
      position: row.position,
      fingerprint: JSON.parse(row.fingerprint) as number[],
      hasText: row.has_text === 1,
      matches: row.matches,
      ...(JSON.parse(row.plan) as StoredPlan),
    })),
  };
}

export async function saveOverview(
  db: BookDatabase,
  isbn: string,
  language: BookLanguage,
  overview: { brief: string; sounds: string[] },
  now = new Date(),
): Promise<void> {
  await ensureSchema(db);
  const timestamp = now.toISOString();
  // The first family's overview stays; it's what their pages were analyzed with.
  await db
    .prepare(
      `INSERT INTO books (isbn, language, overview, created_at, updated_at) VALUES (?1, ?2, ?3, ?4, ?4)
       ON CONFLICT (isbn, language) DO UPDATE SET overview = COALESCE(books.overview, ?3), updated_at = ?4`,
    )
    .bind(isbn, language, JSON.stringify(overview), timestamp)
    .run();
}

/**
 * Adds an analyzed page to the book's shared plan: a page already there
 * (same fingerprint; for a page of pictures only, same place) counts one more
 * family; a new page fills a gap.
 */
export async function savePage(
  db: BookDatabase,
  isbn: string,
  language: BookLanguage,
  position: number,
  text: string,
  analysis: PageAnalysis,
  now = new Date(),
  /** False for the same family's improved plan (improve.ts): it isn't one more family. */
  countMatch = true,
  /** The phone that sent it (hashed), limited to MAX_PAGES_PER_CONTRIBUTOR new pages a book. */
  contributor: string | null = null,
): Promise<"added" | "matched"> {
  await ensureSchema(db);
  const print = fingerprint(text, language);
  const hasText = print.length >= 2;
  const rows = await pageRows(db, isbn, language);
  const same = rows.find((row) =>
    hasText ? similarity(JSON.parse(row.fingerprint), print) >= SAME_PAGE : row.has_text === 0 && row.position === position,
  );
  const timestamp = now.toISOString();
  await db
    .prepare(
      `INSERT INTO books (isbn, language, overview, created_at, updated_at) VALUES (?1, ?2, NULL, ?3, ?3)
       ON CONFLICT (isbn, language) DO UPDATE SET updated_at = ?3`,
    )
    .bind(isbn, language, timestamp)
    .run();
  if (same) {
    if (countMatch) await db.prepare("UPDATE book_pages SET matches = matches + 1 WHERE id = ?1").bind(same.id).run();
    return "matched";
  }
  if (contributor) {
    const { results } = await db
      .prepare("SELECT pages FROM book_page_contributions WHERE isbn = ?1 AND language = ?2 AND contributor = ?3")
      .bind(isbn, language, contributor)
      .all<{ pages: number }>();
    if (Number(results[0]?.pages ?? 0) >= MAX_PAGES_PER_CONTRIBUTOR) return "matched";
  }
  if (rows.length >= MAX_SHARED_PAGES) {
    // Full: a page only one family ever had (the oldest) makes room, so a
    // book filled with pages nobody else has can't lock real ones out.
    // Pages other families confirmed stay.
    const unconfirmed = rows.filter((row) => Number(row.matches) <= 1).sort((a, b) => a.id - b.id)[0];
    if (!unconfirmed) return "matched";
    await db.prepare("DELETE FROM book_pages WHERE id = ?1").bind(unconfirmed.id).run();
  }
  const plan: StoredPlan = {
    cues: hashCues(analysis, text, language),
    ambience: analysis.ambience,
    ambienceSeconds: analysis.ambienceSeconds,
    elements: analysis.elements,
    arrival: analysis.arrival,
    upcoming: analysis.upcoming,
  };
  await db
    .prepare(
      `INSERT INTO book_pages (isbn, language, position, has_text, fingerprint, plan, matches, plan_version, created_at)
       VALUES (?1, ?2, ?3, ?4, ?5, ?6, 1, ?7, ?8)`,
    )
    .bind(isbn, language, position, hasText ? 1 : 0, JSON.stringify(print), JSON.stringify(plan), PLAN_VERSION, timestamp)
    .run();
  if (contributor) {
    await db
      .prepare(
        `INSERT INTO book_page_contributions (isbn, language, contributor, pages) VALUES (?1, ?2, ?3, 1)
         ON CONFLICT (isbn, language, contributor) DO UPDATE SET pages = pages + 1`,
      )
      .bind(isbn, language, contributor)
      .run();
  }
  return "added";
}
