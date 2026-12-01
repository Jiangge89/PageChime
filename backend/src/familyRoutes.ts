/**
 * Family endpoints (src/families.ts). Like the shelf endpoints they need a
 * device session signed in with Apple, except the invite preview (a device
 * session is enough, so the app can say who invited you before you sign in)
 * and the invite page, which is what the link sent by Messages opens.
 *
 *   GET    /v1/family                  → {family: Family | null}
 *   POST   /v1/family  {name?}         → {family}           create; you own it
 *   POST   /v1/family/leave            → {outcome, family: null}
 *   POST   /v1/family/name {name}      → {family}           show (string) or hide (null) your name
 *   POST   /v1/family/invites          → {code, link, expiresAt}   single use, 7 days
 *   DELETE /v1/family/invites          → {cancelled}
 *   GET    /v1/family/invites/<code>   → {inviter, members, expiresAt}
 *   POST   /v1/family/join {code, name?} → {family}
 *   DELETE /v1/family/members/<member> → {family}           owner only
 *   GET    /join/<code>                → a page that opens the app (pagechime://join/<code>);
 *                                        new links point at INVITE_LINK_BASE's /join/ instead
 *
 * Problems come back as {error, code} with code one of FamilyError (with
 * `until` for switched_recently: no joining a different family within 12
 * months of leaving one), or
 * 402 "subscription_required": creating a family and inviting need Plus
 * (someone in the family subscribes; src/entitlement.ts). Joining doesn't.
 */
import { currentAccount, error, json, readJson, sessionFrom, signedOut } from "./accountRoutes";
import {
  cancelInvites,
  cleanName,
  createFamily,
  createInvite,
  DEFAULT_FAMILY_MEMBERS,
  familyView,
  FamilyProblem,
  formatInviteCode,
  joinFamily,
  leaveFamily,
  normalizeInviteCode,
  previewInvite,
  removeFromFamily,
  setFamilyName,
  type FamilyError,
} from "./families";
import { familyNeedsPlus } from "./entitlement";
import type { Env } from "./index";

const MAX_BODY_BYTES = 4 * 1024;

const plusRequired = () => error(402, "a family comes with PageChime Plus", "subscription_required");

export interface FamilyEnv {
  /** Members per family; defaults to DEFAULT_FAMILY_MEMBERS. */
  FAMILY_MAX_MEMBERS?: string;
  /**
   * Where invite links point: the site in site/, whose /join/ page opens the
   * app (a universal link when it's installed). Defaults to this server,
   * whose own /join/ page still answers links sent before.
   */
  INVITE_LINK_BASE?: string;
}

/** INVITE_LINK_BASE without a trailing slash if it's an https address, else this server. */
function inviteBase(env: FamilyEnv, origin: string): string {
  const value = env.INVITE_LINK_BASE?.trim().replace(/\/+$/, "");
  return value && /^https:\/\/[^\s/]+(\/[^\s]*)?$/.test(value) ? value : origin;
}

/**
 * How many people a family may have: 6 by default, the owner and five
 * more, like other family plans. Families come with Plus (no free ones),
 * so the limit is the same for everyone.
 */
export function familyLimit(env: Env & FamilyEnv): number {
  const n = Number(env.FAMILY_MAX_MEMBERS);
  return Number.isInteger(n) && n >= 2 ? n : DEFAULT_FAMILY_MEMBERS;
}

const STATUS: Record<FamilyError, number> = {
  already_in_family: 409,
  not_in_family: 404,
  not_owner: 403,
  family_full: 409,
  too_many_invites: 409,
  invite_invalid: 404,
  not_found: 404,
  switched_recently: 409,
};

function problem(e: unknown): Response {
  if (e instanceof FamilyProblem) {
    if (e.until) return json({ error: e.code.replace(/_/g, " "), code: e.code, until: e.until }, STATUS[e.code]);
    return error(STATUS[e.code], e.code.replace(/_/g, " "), e.code);
  }
  throw e;
}

function escapeHtml(value: string): string {
  return value.replace(/[&<>"']/g, (ch) => `&#${ch.charCodeAt(0)};`);
}

/** The page an invite link opens: a button into the app, and the code to type if that doesn't work. */
function invitePage(code: string | null): Response {
  const display = code ? formatInviteCode(code) : null;
  const body = display
    ? `<h1>加入家庭书架</h1>
<p>有人邀请你在 PageChime 里共用一个书架。<br><span lang="en">You're invited to share a PageChime bookshelf.</span></p>
<p><a class="button" href="pagechime://join/${escapeHtml(display)}">在 PageChime 里打开<br><small lang="en">Open in PageChime</small></a></p>
<p>打不开？在 PageChime 的 设置 → 家庭 → 输入邀请码：<br><span lang="en">Doesn't open? In PageChime, go to Settings → Family → Enter invite code:</span></p>
<p class="code">${escapeHtml(display)}</p>
<p class="small">邀请码 7 天内有效，只能用一次。加入时要先通过 Apple 登录。<br><span lang="en">The code works once, within 7 days. You'll sign in with Apple to join.</span></p>`
    : `<h1>邀请链接无效</h1><p>请让家人重新发一个邀请。<br><span lang="en">This invite link isn't valid. Ask for a new invite.</span></p>`;
  const html = `<!doctype html>
<html lang="zh-Hans"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex"><title>PageChime 家庭邀请</title>
<style>
body{margin:0;padding:32px 20px;font:17px/1.5 -apple-system,system-ui,sans-serif;background:#14162b;color:#f4efe3;text-align:center}
h1{font-size:24px}a.button{display:inline-block;padding:14px 28px;border-radius:14px;background:#e8b64c;color:#14162b;font-weight:600;text-decoration:none}
.code{font:600 28px ui-monospace,monospace;letter-spacing:3px}.small,small{font-size:14px;opacity:.75}
</style></head><body>${body}</body></html>`;
  return new Response(html, {
    status: code ? 200 : 404,
    headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store", "X-Frame-Options": "DENY", "Referrer-Policy": "no-referrer" },
  });
}

function clientIp(request: Request): string {
  return request.headers.get("CF-Connecting-IP") ?? "local";
}

export async function handleFamilyRequest(request: Request, env: Env & FamilyEnv): Promise<Response | null> {
  const url = new URL(request.url);
  const { pathname } = url;

  const page = pathname.match(/^\/join\/([^/]+)$/);
  if (page) {
    if (request.method !== "GET") return error(404, "not found");
    if (!(await env.AUTH_LIMITER.limit({ key: clientIp(request) })).success) return error(429, "rate limited");
    return invitePage(normalizeInviteCode(decodeURIComponent(page[1])));
  }

  if (pathname !== "/v1/family" && !pathname.startsWith("/v1/family/")) return null;
  const session = await sessionFrom(request, env);
  if (!session) return error(401, "session invalid or expired");
  if (!(await env.SOUNDS_LIMITER.limit({ key: session.sub })).success) return error(429, "rate limited");
  const db = env.ACCOUNTS;
  if (!db) return error(503, "accounts unavailable");
  const limit = familyLimit(env);
  const preview = pathname.match(/^\/v1\/family\/invites\/([^/]+)$/);
  const guessing = preview || pathname === "/v1/family/join";
  // Codes are short: also limit tries per network.
  if (guessing && !(await env.AUTH_LIMITER.limit({ key: clientIp(request) })).success) return error(429, "rate limited");

  try {
    if (preview) {
      if (request.method !== "GET") return error(404, "not found");
      const code = normalizeInviteCode(decodeURIComponent(preview[1]));
      if (!code) return error(404, "invite invalid", "invite_invalid");
      return json(await previewInvite(db, code));
    }

    const accountId = await currentAccount(db, session);
    if (!accountId) return signedOut();
    const view = async () => json({ family: await familyView(db, accountId, limit) });

    if (pathname === "/v1/family") {
      if (request.method === "GET") return view();
      if (request.method === "POST") {
        if (await familyNeedsPlus(env, session)) return plusRequired();
        const body = await readJson(request, MAX_BODY_BYTES);
        await createFamily(db, accountId, cleanName(body?.name));
        return view();
      }
      return error(404, "not found");
    }

    if (pathname === "/v1/family/leave" && request.method === "POST") {
      const outcome = await leaveFamily(db, accountId);
      if (!outcome) return error(404, "not in family", "not_in_family");
      return json({ outcome, family: null });
    }

    if (pathname === "/v1/family/name" && request.method === "POST") {
      const body = await readJson(request, MAX_BODY_BYTES);
      if (!body || !("name" in body)) return error(400, "name is required (null hides it)");
      await setFamilyName(db, accountId, cleanName(body.name));
      return view();
    }

    if (pathname === "/v1/family/invites") {
      if (request.method === "POST") {
        if (await familyNeedsPlus(env, session)) return plusRequired();
        const { code, expiresAt } = await createInvite(db, accountId, limit);
        const display = formatInviteCode(code);
        return json({ code: display, link: `${inviteBase(env, url.origin)}/join/${display}`, expiresAt });
      }
      if (request.method === "DELETE") return json({ cancelled: await cancelInvites(db, accountId) });
      return error(404, "not found");
    }

    if (pathname === "/v1/family/join" && request.method === "POST") {
      const body = await readJson(request, MAX_BODY_BYTES);
      const code = normalizeInviteCode(body?.code);
      if (!code) return error(404, "invite invalid", "invite_invalid");
      await joinFamily(db, accountId, code, cleanName(body?.name), limit);
      return view();
    }

    const member = pathname.match(/^\/v1\/family\/members\/(mbr_[A-Za-z0-9_-]{16})$/);
    if (member && request.method === "DELETE") {
      await removeFromFamily(db, accountId, member[1]);
      return view();
    }
    return error(404, "not found");
  } catch (e) {
    return problem(e);
  }
}
