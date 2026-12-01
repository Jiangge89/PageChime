/**
 * Families (docs/book-centered-design.md, 4.2 and stage G): parents who share
 * one bookshelf. A family is a shelf of kind "family" (src/accounts.ts) whose
 * members are its `shelf_members` rows: the creator is "owner", everyone who
 * joined is "member". Its books are ordinary `shelf_books` rows, so the app
 * syncs a family's shelf exactly as it syncs a personal one, and deleting a
 * book leaves the same tombstone.
 *
 * Kept small on purpose: an account is in at most one family. While it is,
 * the app syncs the family's shelf instead of its personal one.
 *
 *   family_invites  single-use codes (stored as hashes) that let a signed-in
 *                   adult join; they expire after a week
 *   family_names    the name a member chose to show the family (the one Apple
 *                   gave at sign-in, if they shared it); without one the app
 *                   shows "家人 N" by joining order
 *
 * Reading records stay on each phone. Post-reading improvements (stage F)
 * reach the family through the shelf: the phone that gets a book's improved
 * plan saves the book, and the shelf sync carries it to everyone.
 *
 * When the owner leaves or deletes their account, the family passes to the
 * member who joined first; when nobody else is left, it's dissolved with its
 * books and invites.
 */
import { ensureSchema, type AccountDatabase } from "./accounts";
import { sha256, textEncoder, toBase64Url } from "./encoding";

/** Members per family, unless the server is configured otherwise. */
export const DEFAULT_FAMILY_MEMBERS = 6;
/** Unused invites a family may have at once. */
export const MAX_OPEN_INVITES = 5;
export const INVITE_TTL_MS = 7 * 24 * 60 * 60 * 1000;
export const MAX_NAME_LENGTH = 40;
/**
 * After leaving a family (or being taken out of one), an account can't join
 * a different family for this long, as with Apple's Family Sharing: a
 * subscription covers a family, not a rotating group of strangers. Going
 * back to the same family, or creating one (which needs Plus), is fine.
 */
export const FAMILY_SWITCH_DAYS = 365;

/** No 0/O, 1/I/L: easy to read aloud and type. */
const INVITE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
const INVITE_LENGTH = 8;

const SCHEMA = [
  `CREATE TABLE IF NOT EXISTS family_invites (
    code_hash TEXT PRIMARY KEY,
    shelf_id TEXT NOT NULL,
    created_by TEXT NOT NULL,
    created_at TEXT NOT NULL,
    expires_at TEXT NOT NULL
  )`,
  `CREATE INDEX IF NOT EXISTS family_invites_shelf ON family_invites (shelf_id)`,
  `CREATE TABLE IF NOT EXISTS family_names (
    shelf_id TEXT NOT NULL,
    account_id TEXT NOT NULL,
    name TEXT NOT NULL,
    PRIMARY KEY (shelf_id, account_id)
  )`,
  // The last family each account left while others stayed in it (FAMILY_SWITCH_DAYS).
  `CREATE TABLE IF NOT EXISTS family_departures (
    account_id TEXT PRIMARY KEY,
    shelf_id TEXT NOT NULL,
    left_at TEXT NOT NULL
  )`,
];

const schemaReady = new WeakMap<AccountDatabase, Promise<void>>();

function ensureFamilySchema(db: AccountDatabase): Promise<void> {
  let ready = schemaReady.get(db);
  if (!ready) {
    ready = (async () => {
      await ensureSchema(db);
      for (const statement of SCHEMA) await db.prepare(statement).run();
    })();
    ready.catch(() => schemaReady.delete(db));
    schemaReady.set(db, ready);
  }
  return ready;
}

function newId(prefix: string): string {
  return `${prefix}_${toBase64Url(crypto.getRandomValues(new Uint8Array(12)))}`;
}

// MARK: - Invite codes

/** A fresh code, e.g. "K7MX4QPA" (shown as "K7MX-4QPA"). */
export function newInviteCode(): string {
  let code = "";
  while (code.length < INVITE_LENGTH) {
    for (const byte of crypto.getRandomValues(new Uint8Array(16))) {
      // 248 = 8 × 31: no symbol is likelier than another.
      if (byte < 248 && code.length < INVITE_LENGTH) code += INVITE_ALPHABET[byte % INVITE_ALPHABET.length];
    }
  }
  return code;
}

/** What someone typed or tapped → the code, or null if it can't be one. */
export function normalizeInviteCode(value: unknown): string | null {
  if (typeof value !== "string" || value.length > 32) return null;
  const code = value.toUpperCase().replace(/[\s-]/g, "");
  if (code.length !== INVITE_LENGTH) return null;
  for (const ch of code) if (!INVITE_ALPHABET.includes(ch)) return null;
  return code;
}

export function formatInviteCode(code: string): string {
  return `${code.slice(0, 4)}-${code.slice(4)}`;
}

async function inviteHash(code: string): Promise<string> {
  return toBase64Url(await sha256(textEncoder.encode(`family-invite:${code}`)));
}

/** A member as other members see them: never the account ID. */
async function memberHandle(shelfId: string, accountId: string): Promise<string> {
  const digest = await sha256(textEncoder.encode(`family-member:${shelfId}:${accountId}`));
  return `mbr_${toBase64Url(digest).slice(0, 16)}`;
}

/** A name to show the family: trimmed, single line, short; null if empty. */
export function cleanName(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const name = value.replace(/[\p{Cc}\p{Zl}\p{Zp}]/gu, " ").replace(/\s+/g, " ").trim();
  if (!name) return null;
  return Array.from(name).slice(0, MAX_NAME_LENGTH).join("");
}

// MARK: - Reading a family

export interface FamilyMember {
  id: string;
  /** The name they chose to show, or null: the app shows "家人 <number>". */
  name: string | null;
  /** 1 for whoever joined first, and so on. */
  number: number;
  role: "owner" | "member";
  joinedAt: string;
  you: boolean;
}

export interface Family {
  id: string;
  role: "owner" | "member";
  members: FamilyMember[];
  /** Invites sent and not yet used or expired. */
  openInvites: number;
  limit: number;
}

/** The family shelf the account is in, if any. */
export async function familyOf(db: AccountDatabase, accountId: string): Promise<{ id: string; role: string } | null> {
  await ensureFamilySchema(db);
  const { results } = await db
    .prepare(
      `SELECT s.id, m.role FROM shelf_members m JOIN shelves s ON s.id = m.shelf_id
       WHERE m.account_id = ?1 AND s.kind = 'family' ORDER BY m.joined_at LIMIT 1`,
    )
    .bind(accountId)
    .all<{ id: string; role: string }>();
  return results[0] ?? null;
}

/** Everyone in a family, by account. */
export async function familyMemberAccounts(db: AccountDatabase, shelfId: string): Promise<string[]> {
  return (await members(db, shelfId)).map((m) => m.account_id);
}

async function members(db: AccountDatabase, shelfId: string) {
  const { results } = await db
    .prepare(
      `SELECT m.account_id, m.role, m.joined_at, n.name FROM shelf_members m
       LEFT JOIN family_names n ON n.shelf_id = m.shelf_id AND n.account_id = m.account_id
       WHERE m.shelf_id = ?1 ORDER BY m.role = 'owner' DESC, m.joined_at, m.rowid`,
    )
    .bind(shelfId)
    .all<{ account_id: string; role: string; joined_at: string; name: string | null }>();
  return results;
}

async function openInvites(db: AccountDatabase, shelfId: string, now: Date): Promise<number> {
  const { results } = await db
    .prepare("SELECT COUNT(*) AS n FROM family_invites WHERE shelf_id = ?1 AND expires_at > ?2")
    .bind(shelfId, now.toISOString())
    .all<{ n: number }>();
  return results[0]?.n ?? 0;
}

export async function familyView(db: AccountDatabase, accountId: string, limit: number, now = new Date()): Promise<Family | null> {
  const family = await familyOf(db, accountId);
  if (!family) return null;
  const rows = await members(db, family.id);
  return {
    id: family.id,
    role: family.role === "owner" ? "owner" : "member",
    members: await Promise.all(
      rows.map(async (row, index) => ({
        id: await memberHandle(family.id, row.account_id),
        name: row.name ?? null,
        number: index + 1,
        role: row.role === "owner" ? ("owner" as const) : ("member" as const),
        joinedAt: row.joined_at,
        you: row.account_id === accountId,
      })),
    ),
    openInvites: await openInvites(db, family.id, now),
    limit,
  };
}

// MARK: - Changing a family

export type FamilyError =
  | "already_in_family"
  | "not_in_family"
  | "not_owner"
  | "family_full"
  | "too_many_invites"
  | "invite_invalid"
  | "not_found"
  | "switched_recently";

export class FamilyProblem extends Error {
  /** For switched_recently: when the account may join a different family (ISO date). */
  readonly until?: string;
  constructor(
    readonly code: FamilyError,
    until?: string,
  ) {
    super(code);
    this.until = until;
  }
}

/**
 * When the account may join this other family, if it left a different one
 * within FAMILY_SWITCH_DAYS; null when it may join now.
 */
export async function switchBlockedUntil(db: AccountDatabase, accountId: string, shelfId: string, now = new Date()): Promise<string | null> {
  await ensureFamilySchema(db);
  const { results } = await db
    .prepare("SELECT shelf_id, left_at FROM family_departures WHERE account_id = ?1")
    .bind(accountId)
    .all<{ shelf_id: string; left_at: string }>();
  const departure = results[0];
  if (!departure || departure.shelf_id === shelfId) return null;
  const until = new Date(Date.parse(departure.left_at) + FAMILY_SWITCH_DAYS * 86_400_000);
  return until > now ? until.toISOString() : null;
}

async function setName(db: AccountDatabase, shelfId: string, accountId: string, name: string | null) {
  if (name) {
    await db
      .prepare(
        `INSERT INTO family_names (shelf_id, account_id, name) VALUES (?1, ?2, ?3)
         ON CONFLICT (shelf_id, account_id) DO UPDATE SET name = ?3`,
      )
      .bind(shelfId, accountId, name)
      .run();
  } else {
    await db.prepare("DELETE FROM family_names WHERE shelf_id = ?1 AND account_id = ?2").bind(shelfId, accountId).run();
  }
}

/** Whether account ?2 is in a family, for a conditional insert. */
const IN_A_FAMILY = "SELECT 1 FROM shelf_members m JOIN shelves s ON s.id = m.shelf_id WHERE m.account_id = ?2 AND s.kind = 'family'";

/** Creates a family with the account as its owner. */
export async function createFamily(db: AccountDatabase, accountId: string, name: string | null, now = new Date()): Promise<string> {
  await ensureFamilySchema(db);
  if (await familyOf(db, accountId)) throw new FamilyProblem("already_in_family");
  const id = newId("shelf");
  const timestamp = now.toISOString();
  await db
    .prepare("INSERT INTO shelves (id, kind, owner_id, name, created_at) VALUES (?1, 'family', ?2, NULL, ?3)")
    .bind(id, accountId, timestamp)
    .run();
  // Only if not in a family by now: two taps at once make one family.
  const added = await db
    .prepare(
      `INSERT INTO shelf_members (shelf_id, account_id, role, joined_at)
       SELECT ?1, ?2, 'owner', ?3 WHERE NOT EXISTS (${IN_A_FAMILY})`,
    )
    .bind(id, accountId, timestamp)
    .run();
  if (!added.meta.changes) {
    await db.prepare("DELETE FROM shelves WHERE id = ?1").bind(id).run();
    throw new FamilyProblem("already_in_family");
  }
  await setName(db, id, accountId, name);
  return id;
}

/** Any member may invite, while the family has room. */
export async function createInvite(
  db: AccountDatabase,
  accountId: string,
  limit: number,
  now = new Date(),
): Promise<{ code: string; expiresAt: string }> {
  const family = await familyOf(db, accountId);
  if (!family) throw new FamilyProblem("not_in_family");
  await db.prepare("DELETE FROM family_invites WHERE shelf_id = ?1 AND expires_at <= ?2").bind(family.id, now.toISOString()).run();
  if ((await members(db, family.id)).length >= limit) throw new FamilyProblem("family_full");
  if ((await openInvites(db, family.id, now)) >= MAX_OPEN_INVITES) throw new FamilyProblem("too_many_invites");
  const code = newInviteCode();
  const expiresAt = new Date(now.getTime() + INVITE_TTL_MS).toISOString();
  await db
    .prepare("INSERT INTO family_invites (code_hash, shelf_id, created_by, created_at, expires_at) VALUES (?1, ?2, ?3, ?4, ?5)")
    .bind(await inviteHash(code), family.id, accountId, now.toISOString(), expiresAt)
    .run();
  return { code, expiresAt };
}

/** Withdraws the family's unused invites. */
export async function cancelInvites(db: AccountDatabase, accountId: string): Promise<number> {
  const family = await familyOf(db, accountId);
  if (!family) throw new FamilyProblem("not_in_family");
  const { meta } = await db.prepare("DELETE FROM family_invites WHERE shelf_id = ?1").bind(family.id).run();
  return meta.changes ?? 0;
}

async function validInvite(db: AccountDatabase, code: string, now: Date) {
  await ensureFamilySchema(db);
  const { results } = await db
    .prepare(
      `SELECT i.code_hash, i.shelf_id, i.created_by, i.expires_at FROM family_invites i
       JOIN shelves s ON s.id = i.shelf_id AND s.kind = 'family'
       WHERE i.code_hash = ?1 AND i.expires_at > ?2`,
    )
    .bind(await inviteHash(code), now.toISOString())
    .all<{ code_hash: string; shelf_id: string; created_by: string; expires_at: string }>();
  return results[0] ?? null;
}

/** What the invitee sees before joining: who invited them and how many are in the family. */
export async function previewInvite(
  db: AccountDatabase,
  code: string,
  now = new Date(),
): Promise<{ inviter: string | null; members: number; expiresAt: string }> {
  const invite = await validInvite(db, code, now);
  if (!invite) throw new FamilyProblem("invite_invalid");
  const rows = await members(db, invite.shelf_id);
  return {
    inviter: rows.find((row) => row.account_id === invite.created_by)?.name ?? null,
    members: rows.length,
    expiresAt: invite.expires_at,
  };
}

/** Joins the invite's family; the code can't be used again. */
export async function joinFamily(
  db: AccountDatabase,
  accountId: string,
  code: string,
  name: string | null,
  limit: number,
  now = new Date(),
): Promise<string> {
  const invite = await validInvite(db, code, now);
  if (!invite) throw new FamilyProblem("invite_invalid");
  const current = await familyOf(db, accountId);
  if (current?.id === invite.shelf_id) return current.id;
  if (current) throw new FamilyProblem("already_in_family");
  const blocked = await switchBlockedUntil(db, accountId, invite.shelf_id, now);
  if (blocked) throw new FamilyProblem("switched_recently", blocked);
  if ((await members(db, invite.shelf_id)).length >= limit) throw new FamilyProblem("family_full");
  // One statement, so people joining at once can't pass the limit, and
  // this account can't end up in two families.
  const added = await db
    .prepare(
      `INSERT INTO shelf_members (shelf_id, account_id, role, joined_at)
       SELECT ?1, ?2, 'member', ?3
       WHERE (SELECT COUNT(*) FROM shelf_members WHERE shelf_id = ?1) < ?4 AND NOT EXISTS (${IN_A_FAMILY})`,
    )
    .bind(invite.shelf_id, accountId, now.toISOString(), limit)
    .run();
  if (!added.meta.changes) {
    throw new FamilyProblem((await familyOf(db, accountId)) ? "already_in_family" : "family_full");
  }
  // Whoever deletes the invite first gets it; the other joiner is taken out again.
  const used = await db.prepare("DELETE FROM family_invites WHERE code_hash = ?1").bind(invite.code_hash).run();
  if (!used.meta.changes) {
    await db.prepare("DELETE FROM shelf_members WHERE shelf_id = ?1 AND account_id = ?2").bind(invite.shelf_id, accountId).run();
    throw new FamilyProblem("invite_invalid");
  }
  await setName(db, invite.shelf_id, accountId, name);
  return invite.shelf_id;
}

/** Shows or hides the account's name in its family. */
export async function setFamilyName(db: AccountDatabase, accountId: string, name: string | null): Promise<void> {
  const family = await familyOf(db, accountId);
  if (!family) throw new FamilyProblem("not_in_family");
  await setName(db, family.id, accountId, name);
}

async function dissolve(db: AccountDatabase, shelfId: string) {
  await db.prepare("DELETE FROM shelf_books WHERE shelf_id = ?1").bind(shelfId).run();
  await db.prepare("DELETE FROM family_invites WHERE shelf_id = ?1").bind(shelfId).run();
  await db.prepare("DELETE FROM family_names WHERE shelf_id = ?1").bind(shelfId).run();
  await db.prepare("DELETE FROM shelf_members WHERE shelf_id = ?1").bind(shelfId).run();
  await db.prepare("DELETE FROM shelves WHERE id = ?1").bind(shelfId).run();
}

/**
 * What happened to the family when someone left:
 *   left        a member left; the family goes on
 *   handedOver  the owner left; the member who joined first owns it now
 *   dissolved   nobody was left; the family and its shelf are gone
 */
export type LeaveOutcome = "left" | "handedOver" | "dissolved";

async function removeMember(db: AccountDatabase, shelfId: string, accountId: string, role: string, now = new Date()): Promise<LeaveOutcome> {
  const others = (await members(db, shelfId)).filter((row) => row.account_id !== accountId);
  if (others.length === 0) {
    await dissolve(db, shelfId);
    return "dissolved";
  }
  // Leaving a family others stay in starts the wait before joining another.
  await db
    .prepare(
      `INSERT INTO family_departures (account_id, shelf_id, left_at) VALUES (?1, ?2, ?3)
       ON CONFLICT (account_id) DO UPDATE SET shelf_id = ?2, left_at = ?3`,
    )
    .bind(accountId, shelfId, now.toISOString())
    .run();
  await db.prepare("DELETE FROM shelf_members WHERE shelf_id = ?1 AND account_id = ?2").bind(shelfId, accountId).run();
  await db.prepare("DELETE FROM family_names WHERE shelf_id = ?1 AND account_id = ?2").bind(shelfId, accountId).run();
  // Their invites go with them: nobody should join through someone who left.
  await db.prepare("DELETE FROM family_invites WHERE shelf_id = ?1 AND created_by = ?2").bind(shelfId, accountId).run();
  if (role !== "owner") return "left";
  const heir = others[0].account_id;
  await db.prepare("UPDATE shelves SET owner_id = ?2 WHERE id = ?1").bind(shelfId, heir).run();
  await db.prepare("UPDATE shelf_members SET role = 'owner' WHERE shelf_id = ?1 AND account_id = ?2").bind(shelfId, heir).run();
  return "handedOver";
}

/**
 * The account leaves its family. The books stay on the family's shelf (they
 * are the family's); the account's own phones keep the copies they have.
 */
export async function leaveFamily(db: AccountDatabase, accountId: string): Promise<LeaveOutcome | null> {
  await ensureFamilySchema(db);
  const family = await familyOf(db, accountId);
  if (!family) return null;
  return removeMember(db, family.id, accountId, family.role);
}

/** The owner takes a member out of the family. */
export async function removeFromFamily(db: AccountDatabase, ownerId: string, memberId: string): Promise<void> {
  await ensureFamilySchema(db);
  const family = await familyOf(db, ownerId);
  if (!family) throw new FamilyProblem("not_in_family");
  if (family.role !== "owner") throw new FamilyProblem("not_owner");
  for (const row of await members(db, family.id)) {
    if (row.account_id === ownerId) continue;
    if ((await memberHandle(family.id, row.account_id)) === memberId) {
      await removeMember(db, family.id, row.account_id, row.role);
      return;
    }
  }
  throw new FamilyProblem("not_found");
}

/**
 * For deleting an account: leaves its family (handing it over or dissolving
 * it), and forgets who added the books it left on the family's shelf.
 */
export async function leaveFamilyForDeletion(db: AccountDatabase, accountId: string): Promise<LeaveOutcome | null> {
  await ensureFamilySchema(db);
  const family = await familyOf(db, accountId);
  const outcome = family ? await removeMember(db, family.id, accountId, family.role) : null;
  // The account is gone: nothing about it is kept, not even when it left a family.
  await db.prepare("DELETE FROM family_departures WHERE account_id = ?1").bind(accountId).run();
  if (!family || !outcome) return null;
  if (outcome !== "dissolved") {
    await db.prepare("UPDATE shelf_books SET added_by = '' WHERE shelf_id = ?1 AND added_by = ?2").bind(family.id, accountId).run();
  }
  return outcome;
}
