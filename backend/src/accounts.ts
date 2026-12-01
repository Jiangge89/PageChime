/**
 * Accounts and their book shelves (D1). Signing in is optional: without an
 * account the bookshelf stays on the phone, as it always has.
 *
 *   accounts        one per Apple ID, known only by a hash of Apple's user ID
 *   account_devices which account each device (App Attest key) is signed in to
 *   shelves         a set of books; every account has one "personal" shelf.
 *                   Families (stage G, src/families.ts) are shelves of kind
 *                   "family" with more members.
 *   shelf_members   who may read and write a shelf, and as what
 *   shelf_books     a book on a shelf, as the app stores it: title, ISBN, each
 *                   page's text and sound plan, feedback, a small cover. Only
 *                   the shelf's members ever see it; it is never shared across
 *                   families (shared plans by ISBN are in src/shared.ts).
 *
 * A deleted book leaves a tombstone (its ID and when, no content), so other
 * devices on the shelf remove it too. Deleting the account removes all its rows.
 *
 * Tables are created on first use.
 */
import type { BookDatabase } from "./shared";
import { sha256, textEncoder, toBase64Url } from "./encoding";
import { leaveFamilyForDeletion, type LeaveOutcome } from "./families";

export type AccountDatabase = BookDatabase;

/** Books per shelf (not counting deleted ones). */
export const MAX_SHELF_BOOKS = 2000;
/**
 * Bytes per shelf (books and covers). A family's picture books come to a
 * few dozen kilobytes each, so this is hundreds of books; it keeps a few
 * accounts from filling the database everything shares.
 */
export const MAX_SHELF_BYTES = 64 * 1024 * 1024;

const SCHEMA = [
  `CREATE TABLE IF NOT EXISTS accounts (
    id TEXT PRIMARY KEY,
    apple_sub TEXT NOT NULL UNIQUE,
    apple_refresh TEXT,
    created_at TEXT NOT NULL,
    seen_at TEXT NOT NULL
  )`,
  `CREATE TABLE IF NOT EXISTS account_devices (
    device TEXT PRIMARY KEY,
    account_id TEXT NOT NULL,
    linked_at TEXT NOT NULL
  )`,
  `CREATE INDEX IF NOT EXISTS account_devices_account ON account_devices (account_id)`,
  `CREATE TABLE IF NOT EXISTS shelves (
    id TEXT PRIMARY KEY,
    kind TEXT NOT NULL,
    owner_id TEXT NOT NULL,
    name TEXT,
    created_at TEXT NOT NULL
  )`,
  `CREATE INDEX IF NOT EXISTS shelves_owner ON shelves (owner_id)`,
  `CREATE TABLE IF NOT EXISTS shelf_members (
    shelf_id TEXT NOT NULL,
    account_id TEXT NOT NULL,
    role TEXT NOT NULL,
    joined_at TEXT NOT NULL,
    PRIMARY KEY (shelf_id, account_id)
  )`,
  `CREATE INDEX IF NOT EXISTS shelf_members_account ON shelf_members (account_id)`,
  `CREATE TABLE IF NOT EXISTS shelf_books (
    shelf_id TEXT NOT NULL,
    book_id TEXT NOT NULL,
    added_by TEXT NOT NULL,
    modified_at TEXT NOT NULL,
    deleted INTEGER NOT NULL DEFAULT 0,
    data TEXT,
    cover TEXT,
    updated_at TEXT NOT NULL,
    PRIMARY KEY (shelf_id, book_id)
  )`,
];

const schemaReady = new WeakMap<AccountDatabase, Promise<void>>();

export function ensureSchema(db: AccountDatabase): Promise<void> {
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

async function hashed(label: string, value: string): Promise<string> {
  return toBase64Url(await sha256(textEncoder.encode(`${label}:${value}`)));
}

/** How a device (session subject) is stored: hashed, like the usage dashboard does. */
export function deviceKey(subject: string): Promise<string> {
  return hashed("account-device", subject);
}

function newId(prefix: string): string {
  return `${prefix}_${toBase64Url(crypto.getRandomValues(new Uint8Array(12)))}`;
}

export interface ShelfInfo {
  id: string;
  kind: string;
  role: string;
  name: string | null;
}

export interface AccountInfo {
  id: string;
  createdAt: string;
  shelves: ShelfInfo[];
}

/** Finds the Apple ID's account or creates it with its personal shelf. */
export async function findOrCreateAccount(
  db: AccountDatabase,
  appleSub: string,
  now = new Date(),
): Promise<{ id: string; created: boolean }> {
  await ensureSchema(db);
  const sub = await hashed("apple-sub", appleSub);
  const timestamp = now.toISOString();
  const existing = await db.prepare("SELECT id FROM accounts WHERE apple_sub = ?1").bind(sub).all<{ id: string }>();
  if (existing.results[0]) {
    await db.prepare("UPDATE accounts SET seen_at = ?2 WHERE id = ?1").bind(existing.results[0].id, timestamp).run();
    return { id: existing.results[0].id, created: false };
  }
  const id = newId("acct");
  const inserted = await db
    .prepare(
      `INSERT INTO accounts (id, apple_sub, created_at, seen_at) VALUES (?1, ?2, ?3, ?3)
       ON CONFLICT (apple_sub) DO NOTHING`,
    )
    .bind(id, sub, timestamp)
    .run();
  if (!inserted.meta.changes) {
    // Another device of the same Apple ID signed in at the same moment.
    const again = await db.prepare("SELECT id FROM accounts WHERE apple_sub = ?1").bind(sub).all<{ id: string }>();
    if (again.results[0]) return { id: again.results[0].id, created: false };
    throw new Error("account not created");
  }
  const shelf = newId("shelf");
  await db
    .prepare("INSERT INTO shelves (id, kind, owner_id, name, created_at) VALUES (?1, 'personal', ?2, NULL, ?3)")
    .bind(shelf, id, timestamp)
    .run();
  await db
    .prepare("INSERT INTO shelf_members (shelf_id, account_id, role, joined_at) VALUES (?1, ?2, 'owner', ?3)")
    .bind(shelf, id, timestamp)
    .run();
  return { id, created: true };
}

export async function setAppleRefreshToken(db: AccountDatabase, accountId: string, sealed: string): Promise<void> {
  await ensureSchema(db);
  await db.prepare("UPDATE accounts SET apple_refresh = ?2 WHERE id = ?1").bind(accountId, sealed).run();
}

/** Signs the device in to the account (and out of any other). */
export async function linkDevice(db: AccountDatabase, subject: string, accountId: string, now = new Date()): Promise<void> {
  await ensureSchema(db);
  await db
    .prepare(
      `INSERT INTO account_devices (device, account_id, linked_at) VALUES (?1, ?2, ?3)
       ON CONFLICT (device) DO UPDATE SET account_id = ?2, linked_at = ?3`,
    )
    .bind(await deviceKey(subject), accountId, now.toISOString())
    .run();
}

export async function unlinkDevice(db: AccountDatabase, subject: string): Promise<void> {
  await ensureSchema(db);
  await db.prepare("DELETE FROM account_devices WHERE device = ?1").bind(await deviceKey(subject)).run();
}

/** The account the device is signed in to, if any. */
export async function linkedAccount(db: AccountDatabase, subject: string): Promise<string | null> {
  await ensureSchema(db);
  const { results } = await db
    .prepare(
      `SELECT a.id FROM account_devices d JOIN accounts a ON a.id = d.account_id WHERE d.device = ?1`,
    )
    .bind(await deviceKey(subject))
    .all<{ id: string }>();
  return results[0]?.id ?? null;
}

export async function accountInfo(db: AccountDatabase, accountId: string): Promise<AccountInfo | null> {
  await ensureSchema(db);
  const account = await db
    .prepare("SELECT id, created_at FROM accounts WHERE id = ?1")
    .bind(accountId)
    .all<{ id: string; created_at: string }>();
  if (!account.results[0]) return null;
  const shelves = await db
    .prepare(
      `SELECT s.id, s.kind, s.name, m.role FROM shelf_members m JOIN shelves s ON s.id = m.shelf_id
       WHERE m.account_id = ?1 ORDER BY s.kind = 'personal' DESC, m.joined_at`,
    )
    .bind(accountId)
    .all<ShelfInfo>();
  return {
    id: account.results[0].id,
    createdAt: account.results[0].created_at,
    shelves: shelves.results.map(({ id, kind, role, name }) => ({ id, kind, role, name: name ?? null })),
  };
}

/** The account's role on the shelf, or null if it isn't a member. */
export async function shelfRole(db: AccountDatabase, shelfId: string, accountId: string): Promise<string | null> {
  await ensureSchema(db);
  const { results } = await db
    .prepare("SELECT role FROM shelf_members WHERE shelf_id = ?1 AND account_id = ?2")
    .bind(shelfId, accountId)
    .all<{ role: string }>();
  return results[0]?.role ?? null;
}

// MARK: - Books on a shelf

export interface ShelfEntry {
  id: string;
  modifiedAt: string;
  deleted: boolean;
}

export interface ShelfBook extends ShelfEntry {
  /** The app's StoredBook, as it sent it; null once deleted. */
  book: unknown;
  /** Base64 JPEG thumbnail. */
  cover: string | null;
}

export async function listShelf(db: AccountDatabase, shelfId: string): Promise<ShelfEntry[]> {
  await ensureSchema(db);
  const { results } = await db
    .prepare("SELECT book_id, modified_at, deleted FROM shelf_books WHERE shelf_id = ?1 ORDER BY modified_at DESC")
    .bind(shelfId)
    .all<{ book_id: string; modified_at: string; deleted: number }>();
  return results.map((row) => ({ id: row.book_id, modifiedAt: row.modified_at, deleted: row.deleted === 1 }));
}

export async function getShelfBook(db: AccountDatabase, shelfId: string, bookId: string): Promise<ShelfBook | null> {
  await ensureSchema(db);
  const { results } = await db
    .prepare("SELECT modified_at, deleted, data, cover FROM shelf_books WHERE shelf_id = ?1 AND book_id = ?2")
    .bind(shelfId, bookId)
    .all<{ modified_at: string; deleted: number; data: string | null; cover: string | null }>();
  const row = results[0];
  if (!row) return null;
  return {
    id: bookId,
    modifiedAt: row.modified_at,
    deleted: row.deleted === 1,
    book: row.data ? JSON.parse(row.data) : null,
    cover: row.cover,
  };
}

export type PutResult = "saved" | "older" | "full";

/**
 * Saves a book, or deletes it (book null), unless the shelf already has a
 * newer change to it: the latest edit wins, wherever it was made.
 */
export async function putShelfBook(
  db: AccountDatabase,
  shelfId: string,
  bookId: string,
  change: { modifiedAt: string; book: unknown | null; cover: string | null; by: string },
  now = new Date(),
  maxShelfBytes = MAX_SHELF_BYTES,
): Promise<PutResult> {
  await ensureSchema(db);
  const current = await db
    .prepare("SELECT modified_at, deleted FROM shelf_books WHERE shelf_id = ?1 AND book_id = ?2")
    .bind(shelfId, bookId)
    .all<{ modified_at: string; deleted: number }>();
  const existing = current.results[0];
  if (existing && existing.modified_at > change.modifiedAt) return "older";
  if (change.book !== null && (!existing || existing.deleted === 1)) {
    const count = await db
      .prepare("SELECT COUNT(*) AS n FROM shelf_books WHERE shelf_id = ?1 AND deleted = 0")
      .bind(shelfId)
      .all<{ n: number }>();
    if ((count.results[0]?.n ?? 0) >= MAX_SHELF_BOOKS) return "full";
  }
  const deleted = change.book === null;
  if (!deleted) {
    const size = JSON.stringify(change.book).length + (change.cover?.length ?? 0);
    const { results } = await db
      .prepare(
        `SELECT COALESCE(SUM(LENGTH(data) + COALESCE(LENGTH(cover), 0)), 0) AS bytes FROM shelf_books
         WHERE shelf_id = ?1 AND deleted = 0 AND book_id != ?2`,
      )
      .bind(shelfId, bookId)
      .all<{ bytes: number }>();
    if (Number(results[0]?.bytes ?? 0) + size > maxShelfBytes) return "full";
  }
  await db
    .prepare(
      `INSERT INTO shelf_books (shelf_id, book_id, added_by, modified_at, deleted, data, cover, updated_at)
       VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
       ON CONFLICT (shelf_id, book_id) DO UPDATE SET
         modified_at = ?4, deleted = ?5, data = ?6, cover = ?7, updated_at = ?8`,
    )
    .bind(
      shelfId,
      bookId,
      change.by,
      change.modifiedAt,
      deleted ? 1 : 0,
      deleted ? null : JSON.stringify(change.book),
      deleted ? null : change.cover,
      now.toISOString(),
    )
    .run();
  return "saved";
}

// MARK: - Deleting an account

/**
 * Removes the account and everything stored for it: its personal shelf and
 * the books on it, its shelf memberships, its devices. Returns the sealed
 * Apple refresh token, if one was kept, so access can be revoked.
 *
 * Shared plans by ISBN stay: they hold only sound choices and hashes, can't
 * be traced to the account, and other families rely on them.
 */
export async function deleteAccount(
  db: AccountDatabase,
  accountId: string,
): Promise<{ appleRefresh: string | null; family: LeaveOutcome | null } | null> {
  await ensureSchema(db);
  const account = await db
    .prepare("SELECT apple_refresh FROM accounts WHERE id = ?1")
    .bind(accountId)
    .all<{ apple_refresh: string | null }>();
  if (!account.results[0]) return null;
  // Its family passes to the member who joined first, or is dissolved if
  // nobody else is in it (src/families.ts).
  const family = await leaveFamilyForDeletion(db, accountId);
  const owned = await db
    .prepare("SELECT id FROM shelves WHERE owner_id = ?1 AND kind = 'personal'")
    .bind(accountId)
    .all<{ id: string }>();
  for (const { id } of owned.results) {
    await db.prepare("DELETE FROM shelf_books WHERE shelf_id = ?1").bind(id).run();
    await db.prepare("DELETE FROM shelf_members WHERE shelf_id = ?1").bind(id).run();
    await db.prepare("DELETE FROM shelves WHERE id = ?1").bind(id).run();
  }
  // Shelves shared with others (families, stage G) keep their books; the
  // account just leaves them.
  await db.prepare("DELETE FROM shelf_members WHERE account_id = ?1").bind(accountId).run();
  await db.prepare("DELETE FROM account_devices WHERE account_id = ?1").bind(accountId).run();
  await db.prepare("DELETE FROM accounts WHERE id = ?1").bind(accountId).run();
  return { appleRefresh: account.results[0].apple_refresh, family };
}
