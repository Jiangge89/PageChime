/**
 * Sharing post-reading improvements across families
 * (docs/book-centered-design.md, sections 7 and 13 stage I).
 *
 * A book's shared plan (shared.ts) starts as the first family's analysis.
 * When a family with sharing on gets a book improved (improve.ts), what the
 * improvement changed on each page becomes their *votes* for that page of the
 * shared plan: a cue added or taken out, a drawn thing added or taken out, a
 * new background. One family's votes don't change the shared plan on their
 * own. An edit is accepted when
 *
 *     support − opposition ≥ SHARE_MIN_SUPPORT (2)
 *
 * where each family counts once, or SHARE_FEEDBACK_WEIGHT (2) times when the
 * parent asked for that edit themselves ("that's wrong": the sound they marked
 * wrong taken out, or the one they chose put in), and opposition is the
 * families voting the other way on the same page. So two families agreeing
 * change it, and so does one parent's explicit "that's wrong", but at most
 * SHARE_SOLO_CAP (3) such single-family edits per family per book: one bad or
 * malicious upload can't rewrite a book. A family must also have the page
 * itself (its fingerprint matched) to vote on it.
 *
 * Accepted edits are applied to the shared pages, consumed from the votes,
 * and logged with the shared plan's next version, so families who already
 * have the book get the same edits the next time they open it
 * (GET /v1/books/<isbn>?since=<version>). Families whose votes were accepted
 * are credited, anonymously.
 *
 * Like the shared plan, nothing here holds book text: cues are phrase hashes,
 * pages are fingerprints, and a family is a hash of its device (or account)
 * and the book, so its votes can't be linked across books.
 */
import { sha256, textEncoder, toBase64Url } from "./encoding";
import {
  ensureSchema as ensureBookSchema,
  pageRows,
  SAME_PAGE,
  similarity,
  type BookDatabase,
  type BookLanguage,
  type SharedCue,
  type StoredPlan,
} from "./shared";

// MARK: - The rule

export interface SharingConfig {
  /** Net support an edit needs. */
  minSupport: number;
  /** What a parent's own "that's wrong" counts for. */
  feedbackWeight: number;
  /** Edits one family alone may get accepted per book. */
  soloCap: number;
}

export const DEFAULT_SHARING_CONFIG: SharingConfig = { minSupport: 2, feedbackWeight: 2, soloCap: 3 };

export interface SharingEnv {
  SHARE_MIN_SUPPORT?: string;
  SHARE_FEEDBACK_WEIGHT?: string;
  SHARE_SOLO_CAP?: string;
}

export function sharingConfig(env: SharingEnv): SharingConfig {
  const number = (value: string | undefined, fallback: number, valid: (n: number) => boolean) => {
    const n = Number(value);
    return value !== undefined && value !== "" && Number.isFinite(n) && valid(n) ? n : fallback;
  };
  const d = DEFAULT_SHARING_CONFIG;
  return {
    minSupport: number(env.SHARE_MIN_SUPPORT, d.minSupport, (n) => n >= 1),
    feedbackWeight: number(env.SHARE_FEEDBACK_WEIGHT, d.feedbackWeight, (n) => n >= 1),
    soloCap: number(env.SHARE_SOLO_CAP, d.soloCap, (n) => n >= 0),
  };
}

/** One change to one page of a shared plan. */
export type Edit =
  | { kind: "addCue"; cue: SharedCue }
  | { kind: "removeCue"; id: string; pos: number }
  | { kind: "addElement"; id: string }
  | { kind: "removeElement"; id: string }
  | { kind: "ambience"; ids: string[]; seconds?: number };

export interface Vote {
  edit: Edit;
  /** The parent asked for it ("that's wrong"). */
  feedback: boolean;
}

/** What a page plays, as hashes. */
export interface PlanSnapshot {
  cues: SharedCue[];
  elements: string[];
  /** Null: the scene carries on. */
  ambience: string[] | null;
  ambienceSeconds?: number | null;
}

/** Cues of the same sound this close on the page (0...1) are the same cue. */
const NEAR = 0.2;
const MAX_CUES = 16;
const MAX_VOTES = 24;

const near = (a: number, b: number) => Math.abs(a - b) <= NEAR + 1e-9;
const sameSet = (a: string[], b: string[]) => [...a].sort().join(",") === [...b].sort().join(",");

export function sameEdit(a: Edit, b: Edit): boolean {
  switch (a.kind) {
    case "addCue":
      return b.kind === "addCue" && a.cue.id === b.cue.id && near(a.cue.pos, b.cue.pos);
    case "removeCue":
      return b.kind === "removeCue" && a.id === b.id && near(a.pos, b.pos);
    case "addElement":
    case "removeElement":
      return b.kind === a.kind && a.id === b.id;
    case "ambience":
      return b.kind === "ambience" && sameSet(a.ids, b.ids);
  }
}

/** Votes the other way: adding what the other takes out, or another background. */
export function opposes(a: Edit, b: Edit): boolean {
  switch (a.kind) {
    case "addCue":
      return b.kind === "removeCue" && a.cue.id === b.id && near(a.cue.pos, b.pos);
    case "removeCue":
      return b.kind === "addCue" && a.id === b.cue.id && near(a.pos, b.cue.pos);
    case "addElement":
      return b.kind === "removeElement" && a.id === b.id;
    case "removeElement":
      return b.kind === "addElement" && a.id === b.id;
    case "ambience":
      return b.kind === "ambience" && !sameSet(a.ids, b.ids);
  }
}

export interface PageFeedback {
  /** Sounds the parent marked wrong on this page. */
  wrong: Set<string>;
  /** Sounds they chose instead. */
  chosen: Set<string>;
}

/**
 * What an improvement changed on a page, as votes. With `removalsOnly` (a
 * page this phone knows only by its fingerprint, rewritten from what was
 * heard, whose new phrases may not be the book's), only sounds the parent
 * marked wrong that are gone from the page.
 */
export function proposedEdits(before: PlanSnapshot, after: PlanSnapshot, feedback: PageFeedback, removalsOnly = false): Vote[] {
  const votes: Vote[] = [];
  if (removalsOnly) {
    for (const cue of before.cues) {
      if (feedback.wrong.has(cue.id) && !after.cues.some((c) => c.id === cue.id)) {
        votes.push({ edit: { kind: "removeCue", id: cue.id, pos: cue.pos }, feedback: true });
      }
    }
    for (const id of before.elements) {
      if (feedback.wrong.has(id) && !after.elements.includes(id)) votes.push({ edit: { kind: "removeElement", id }, feedback: true });
    }
    return votes.slice(0, MAX_VOTES);
  }
  // Cues kept are paired up first, so a moved phrase isn't counted twice.
  const unmatched = [...after.cues];
  const removed: SharedCue[] = [];
  for (const cue of before.cues) {
    const i = unmatched.findIndex((c) => c.id === cue.id && near(c.pos, cue.pos));
    if (i >= 0) unmatched.splice(i, 1);
    else removed.push(cue);
  }
  for (const cue of removed) votes.push({ edit: { kind: "removeCue", id: cue.id, pos: cue.pos }, feedback: feedback.wrong.has(cue.id) });
  for (const cue of unmatched) votes.push({ edit: { kind: "addCue", cue }, feedback: feedback.chosen.has(cue.id) });
  for (const id of before.elements) {
    if (!after.elements.includes(id)) votes.push({ edit: { kind: "removeElement", id }, feedback: feedback.wrong.has(id) });
  }
  for (const id of after.elements) {
    if (!before.elements.includes(id)) votes.push({ edit: { kind: "addElement", id }, feedback: feedback.chosen.has(id) });
  }
  if (after.ambience !== null && !(before.ambience !== null && sameSet(before.ambience, after.ambience))) {
    const seconds = after.ambienceSeconds ? { seconds: after.ambienceSeconds } : {};
    votes.push({ edit: { kind: "ambience", ids: after.ambience, ...seconds }, feedback: false });
  }
  return votes.slice(0, MAX_VOTES);
}

/** A family's votes on a page, updated by their latest improvement: a new vote replaces an older one on the same thing. */
export function mergeVotes(older: Vote[], newer: Vote[]): Vote[] {
  const kept = older.filter((o) => !newer.some((n) => sameEdit(o.edit, n.edit) || opposes(o.edit, n.edit)));
  return [...kept, ...newer].slice(-MAX_VOTES);
}

export interface Proposal {
  contributor: string;
  /** The shared page (book_pages.id). */
  page: number;
  votes: Vote[];
}

export interface Accepted {
  page: number;
  edit: Edit;
  /** The families whose votes it was. */
  supporters: string[];
  /** Accepted on one family's own feedback. */
  solo: boolean;
}

/**
 * Which edits the votes carry (proposals oldest first). `soloUsed` counts
 * each family's single-family edits accepted so far for the book, and is
 * updated.
 */
export function tally(proposals: Proposal[], config: SharingConfig, soloUsed: Map<string, number>): Accepted[] {
  const accepted: Accepted[] = [];
  const pages = [...new Set(proposals.map((p) => p.page))];
  for (const page of pages) {
    const onPage = proposals.filter((p) => p.page === page);
    const groups: { edit: Edit; weights: Map<string, number> }[] = [];
    for (const proposal of onPage) {
      for (const vote of proposal.votes) {
        let group = groups.find((g) => sameEdit(g.edit, vote.edit));
        if (!group) {
          group = { edit: vote.edit, weights: new Map() };
          groups.push(group);
        }
        const weight = vote.feedback ? config.feedbackWeight : 1;
        group.weights.set(proposal.contributor, Math.max(group.weights.get(proposal.contributor) ?? 0, weight));
      }
    }
    for (const group of groups) {
      const support = [...group.weights.values()].reduce((a, b) => a + b, 0);
      const against = new Map<string, number>();
      for (const other of groups) {
        if (!opposes(group.edit, other.edit)) continue;
        for (const [contributor, weight] of other.weights) {
          if (!group.weights.has(contributor)) against.set(contributor, Math.max(against.get(contributor) ?? 0, weight));
        }
      }
      const opposition = [...against.values()].reduce((a, b) => a + b, 0);
      if (support - opposition < config.minSupport) continue;
      const supporters = [...group.weights.keys()];
      const solo = supporters.length === 1;
      if (solo) {
        const used = soloUsed.get(supporters[0]) ?? 0;
        if (used >= config.soloCap) continue;
        soloUsed.set(supporters[0], used + 1);
      }
      accepted.push({ page, edit: group.edit, supporters, solo });
    }
  }
  return accepted;
}

/** Applies an edit to a page's plan; false if it was already so. */
export function applyEdit(plan: StoredPlan, edit: Edit): boolean {
  switch (edit.kind) {
    case "addCue": {
      if (plan.cues.some((c) => c.id === edit.cue.id && near(c.pos, edit.cue.pos)) || plan.cues.length >= MAX_CUES) return false;
      plan.cues = [...plan.cues, edit.cue].sort((a, b) => a.pos - b.pos);
      return true;
    }
    case "removeCue": {
      const candidates = plan.cues
        .map((c, i) => ({ i, d: Math.abs(c.pos - edit.pos) }))
        .filter(({ i, d }) => plan.cues[i].id === edit.id && d <= NEAR + 1e-9)
        .sort((a, b) => a.d - b.d);
      if (candidates.length === 0) return false;
      plan.cues = plan.cues.filter((_, i) => i !== candidates[0].i);
      return true;
    }
    case "addElement":
      if (plan.elements.includes(edit.id) || plan.elements.length >= MAX_CUES) return false;
      plan.elements = [...plan.elements, edit.id];
      return true;
    case "removeElement":
      if (!plan.elements.includes(edit.id)) return false;
      plan.elements = plan.elements.filter((id) => id !== edit.id);
      return true;
    case "ambience":
      if (plan.ambience !== null && sameSet(plan.ambience, edit.ids)) return false;
      plan.ambience = [...edit.ids];
      plan.ambienceSeconds = edit.seconds ?? null;
      return true;
  }
}

// MARK: - Storage (the same database as shared.ts)

const SCHEMA = [
  // Each family's votes on a page of a shared plan, until they're accepted.
  `CREATE TABLE IF NOT EXISTS shared_proposals (
    isbn TEXT NOT NULL,
    language TEXT NOT NULL,
    page_id INTEGER NOT NULL,
    contributor TEXT NOT NULL,
    votes TEXT NOT NULL,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    PRIMARY KEY (isbn, language, page_id, contributor)
  )`,
  // Accepted edits by version: what a family with an older copy applies.
  `CREATE TABLE IF NOT EXISTS shared_changes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    isbn TEXT NOT NULL,
    language TEXT NOT NULL,
    version INTEGER NOT NULL,
    page_id INTEGER NOT NULL,
    edit TEXT NOT NULL,
    families INTEGER NOT NULL,
    created_at TEXT NOT NULL
  )`,
  `CREATE INDEX IF NOT EXISTS shared_changes_book ON shared_changes (isbn, language, version)`,
  // Credits: how many of a family's edits each book took.
  `CREATE TABLE IF NOT EXISTS shared_contributors (
    isbn TEXT NOT NULL,
    language TEXT NOT NULL,
    contributor TEXT NOT NULL,
    accepted INTEGER NOT NULL DEFAULT 0,
    solo INTEGER NOT NULL DEFAULT 0,
    first_at TEXT NOT NULL,
    last_at TEXT NOT NULL,
    PRIMARY KEY (isbn, language, contributor)
  )`,
];

const schemaReady = new WeakMap<BookDatabase, Promise<void>>();

function ensureSchema(db: BookDatabase): Promise<void> {
  let ready = schemaReady.get(db);
  if (!ready) {
    ready = (async () => {
      await ensureBookSchema(db);
      for (const statement of SCHEMA) await db.prepare(statement).run();
    })();
    ready.catch(() => schemaReady.delete(db));
    schemaReady.set(db, ready);
  }
  return ready;
}

/** A family as the shared plan of one book knows it: not linkable to its other books. */
export async function contributorOf(owner: string, isbn: string, language: BookLanguage): Promise<string> {
  return toBase64Url((await sha256(textEncoder.encode(`share-contributor:${owner}:${isbn}:${language}`))).slice(0, 12));
}

/** A page of the family's improved book. */
export interface ImprovedPage {
  position: number;
  /** Of the page's text; empty for a page of pictures only. */
  fingerprint: number[];
  before: PlanSnapshot;
  after: PlanSnapshot;
  /** See `proposedEdits`. */
  removalsOnly: boolean;
}

export interface Improvement {
  isbn: string;
  language: BookLanguage;
  contributor: string;
  pages: ImprovedPage[];
  /** What the parent marked wrong in the readings, and chose instead. */
  feedback: { page: number | null; soundID: string; replacement: string | null }[];
}

export interface ShareOutcome {
  /** Votes this improvement made. */
  votes: number;
  /** Edits accepted now (this family's or others'). */
  accepted: number;
  version: number;
}

async function currentVersion(db: BookDatabase, isbn: string, language: BookLanguage): Promise<number> {
  const { results } = await db
    .prepare("SELECT MAX(version) AS v FROM shared_changes WHERE isbn = ?1 AND language = ?2")
    .bind(isbn, language)
    .all<{ v: number | null }>();
  return Number(results[0]?.v ?? 0) || 1;
}

function feedbackOn(improvement: Improvement, page: number): PageFeedback {
  const marks = improvement.feedback.filter((f) => f.page === null || f.page === page);
  return {
    wrong: new Set(marks.map((f) => f.soundID)),
    chosen: new Set(marks.flatMap((f) => (f.replacement ? [f.replacement] : []))),
  };
}

/**
 * Records a family's improvement as votes on the shared plan's pages it
 * has, then accepts whatever the votes now carry.
 */
export async function shareImprovement(db: BookDatabase, improvement: Improvement, config: SharingConfig, now = new Date()): Promise<ShareOutcome> {
  await ensureSchema(db);
  const { isbn, language, contributor } = improvement;
  const rows = await pageRows(db, isbn, language);
  const timestamp = now.toISOString();
  let voted = 0;
  for (const page of improvement.pages) {
    const hasText = page.fingerprint.length >= 2;
    const row = hasText
      ? rows
          .map((r) => ({ r, s: similarity(JSON.parse(r.fingerprint) as number[], page.fingerprint) }))
          .filter(({ s }) => s >= SAME_PAGE)
          .sort((a, b) => b.s - a.s)[0]?.r
      : rows.find((r) => r.has_text === 0 && r.position === page.position);
    if (!row) continue;
    const votes = proposedEdits(page.before, page.after, feedbackOn(improvement, page.position), page.removalsOnly);
    if (votes.length === 0) continue;
    voted += votes.length;
    const { results } = await db
      .prepare("SELECT votes FROM shared_proposals WHERE isbn = ?1 AND language = ?2 AND page_id = ?3 AND contributor = ?4")
      .bind(isbn, language, row.id, contributor)
      .all<{ votes: string }>();
    const merged = mergeVotes(results[0] ? (JSON.parse(results[0].votes) as Vote[]) : [], votes);
    await db
      .prepare(
        `INSERT INTO shared_proposals (isbn, language, page_id, contributor, votes, created_at, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?6)
         ON CONFLICT (isbn, language, page_id, contributor) DO UPDATE SET votes = ?5, updated_at = ?6`,
      )
      .bind(isbn, language, row.id, contributor, JSON.stringify(merged), timestamp)
      .run();
  }
  const { accepted, version } = await acceptVotes(db, isbn, language, config, now);
  return { votes: voted, accepted, version };
}

/** Applies what the book's votes carry; returns how many edits and the version. */
export async function acceptVotes(
  db: BookDatabase,
  isbn: string,
  language: BookLanguage,
  config: SharingConfig,
  now = new Date(),
): Promise<{ accepted: number; version: number }> {
  await ensureSchema(db);
  const timestamp = now.toISOString();
  const { results: stored } = await db
    .prepare("SELECT page_id, contributor, votes FROM shared_proposals WHERE isbn = ?1 AND language = ?2 ORDER BY created_at, contributor")
    .bind(isbn, language)
    .all<{ page_id: number; contributor: string; votes: string }>();
  let version = await currentVersion(db, isbn, language);
  if (stored.length === 0) return { accepted: 0, version };
  const proposals: Proposal[] = stored.map((p) => ({ contributor: p.contributor, page: p.page_id, votes: JSON.parse(p.votes) as Vote[] }));
  const { results: credits } = await db
    .prepare("SELECT contributor, solo FROM shared_contributors WHERE isbn = ?1 AND language = ?2")
    .bind(isbn, language)
    .all<{ contributor: string; solo: number }>();
  const soloUsed = new Map(credits.map((c) => [c.contributor, Number(c.solo)]));
  const accepted = tally(proposals, config, soloUsed);
  if (accepted.length === 0) return { accepted: 0, version };

  const rows = new Map((await pageRows(db, isbn, language)).map((r) => [r.id, r]));
  const plans = new Map<number, StoredPlan>();
  const applied: Accepted[] = [];
  for (const edit of accepted) {
    const row = rows.get(edit.page);
    if (!row) continue;
    const plan = plans.get(edit.page) ?? (JSON.parse(row.plan) as StoredPlan);
    plans.set(edit.page, plan);
    if (applyEdit(plan, edit.edit)) applied.push(edit);
  }
  if (applied.length > 0) {
    version += 1;
    for (const [id, plan] of plans) {
      await db.prepare("UPDATE book_pages SET plan = ?2 WHERE id = ?1").bind(id, JSON.stringify(plan)).run();
    }
    for (const edit of applied) {
      await db
        .prepare("INSERT INTO shared_changes (isbn, language, version, page_id, edit, families, created_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)")
        .bind(isbn, language, version, edit.page, JSON.stringify(edit.edit), edit.supporters.length, timestamp)
        .run();
    }
    await db.prepare("UPDATE books SET updated_at = ?3 WHERE isbn = ?1 AND language = ?2").bind(isbn, language, timestamp).run();
  }
  // Credit the families whose votes changed the plan.
  const credited = new Map<string, { accepted: number; solo: number }>();
  for (const edit of applied) {
    for (const contributor of edit.supporters) {
      const c = credited.get(contributor) ?? { accepted: 0, solo: 0 };
      c.accepted += 1;
      if (edit.solo) c.solo += 1;
      credited.set(contributor, c);
    }
  }
  for (const [contributor, c] of credited) {
    await db
      .prepare(
        `INSERT INTO shared_contributors (isbn, language, contributor, accepted, solo, first_at, last_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?6)
         ON CONFLICT (isbn, language, contributor) DO UPDATE SET accepted = accepted + ?4, solo = solo + ?5, last_at = ?6`,
      )
      .bind(isbn, language, contributor, c.accepted, c.solo, timestamp)
      .run();
  }
  // Accepted votes are used up (also those that turned out to change nothing).
  for (const proposal of proposals) {
    const left = proposal.votes.filter(
      (v) => !accepted.some((a) => a.page === proposal.page && a.supporters.includes(proposal.contributor) && sameEdit(a.edit, v.edit)),
    );
    if (left.length === proposal.votes.length) continue;
    const statement =
      left.length === 0
        ? db.prepare("DELETE FROM shared_proposals WHERE isbn = ?1 AND language = ?2 AND page_id = ?3 AND contributor = ?4")
        : db.prepare("UPDATE shared_proposals SET votes = ?5, updated_at = ?6 WHERE isbn = ?1 AND language = ?2 AND page_id = ?3 AND contributor = ?4");
    await (left.length === 0
      ? statement.bind(isbn, language, proposal.page, proposal.contributor)
      : statement.bind(isbn, language, proposal.page, proposal.contributor, JSON.stringify(left), timestamp)
    ).run();
  }
  return { accepted: applied.length, version };
}

/** Credits a family for pages its improvement added to the shared plan (gaps it filled). */
export async function creditFamily(db: BookDatabase, isbn: string, language: BookLanguage, contributor: string, pages: number, now = new Date()): Promise<void> {
  await ensureSchema(db);
  const timestamp = now.toISOString();
  await db
    .prepare(
      `INSERT INTO shared_contributors (isbn, language, contributor, accepted, solo, first_at, last_at) VALUES (?1, ?2, ?3, ?4, 0, ?5, ?5)
       ON CONFLICT (isbn, language, contributor) DO UPDATE SET accepted = accepted + ?4, last_at = ?5`,
    )
    .bind(isbn, language, contributor, pages, timestamp)
    .run();
}

/** A family stopped sharing, or removed the book: its votes not yet accepted go. Accepted edits stay (no text in them). */
export async function withdrawVotes(db: BookDatabase, isbn: string, language: BookLanguage, contributor: string): Promise<number> {
  await ensureSchema(db);
  const { meta } = await db
    .prepare("DELETE FROM shared_proposals WHERE isbn = ?1 AND language = ?2 AND contributor = ?3")
    .bind(isbn, language, contributor)
    .run();
  return meta.changes ?? 0;
}

export interface SharedUpdates {
  /** The shared plan's version: 1 as first shared, one more each time edits are accepted. */
  version: number;
  /** Families whose improvements the shared plan took. */
  families: number;
  /** This family's part, when asked by a family. */
  mine?: { accepted: number; pending: number };
  /** Edits after the version asked about; `page` indexes `pages` of the shared book. */
  changes?: { version: number; page: number; edit: Edit }[];
}

const MAX_CHANGES = 400;

/** The shared plan's version, credits, this family's part and the edits since `since`. */
export async function sharedUpdates(
  db: BookDatabase,
  isbn: string,
  language: BookLanguage,
  options: { since?: number; contributor?: string } = {},
): Promise<SharedUpdates> {
  await ensureSchema(db);
  const version = await currentVersion(db, isbn, language);
  const { results: families } = await db
    .prepare("SELECT COUNT(*) AS n FROM shared_contributors WHERE isbn = ?1 AND language = ?2 AND accepted > 0")
    .bind(isbn, language)
    .all<{ n: number }>();
  const updates: SharedUpdates = { version, families: Number(families[0]?.n ?? 0) };
  if (options.contributor) {
    const { results: credit } = await db
      .prepare("SELECT accepted FROM shared_contributors WHERE isbn = ?1 AND language = ?2 AND contributor = ?3")
      .bind(isbn, language, options.contributor)
      .all<{ accepted: number }>();
    const { results: pending } = await db
      .prepare("SELECT votes FROM shared_proposals WHERE isbn = ?1 AND language = ?2 AND contributor = ?3")
      .bind(isbn, language, options.contributor)
      .all<{ votes: string }>();
    updates.mine = {
      accepted: Number(credit[0]?.accepted ?? 0),
      pending: pending.reduce((sum, p) => sum + (JSON.parse(p.votes) as Vote[]).length, 0),
    };
  }
  if (options.since !== undefined && options.since < version) {
    const index = new Map((await pageRows(db, isbn, language)).map((r, i) => [r.id, i]));
    const { results } = await db
      .prepare("SELECT version, page_id, edit FROM shared_changes WHERE isbn = ?1 AND language = ?2 AND version > ?3 ORDER BY version, id LIMIT ?4")
      .bind(isbn, language, options.since, MAX_CHANGES)
      .all<{ version: number; page_id: number; edit: string }>();
    updates.changes = results.flatMap((c) => {
      const page = index.get(c.page_id);
      return page === undefined ? [] : [{ version: Number(c.version), page, edit: JSON.parse(c.edit) as Edit }];
    });
  }
  return updates;
}
