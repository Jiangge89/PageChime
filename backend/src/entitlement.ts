/**
 * Who has PageChime Plus: a device whose own App Store subscription the
 * server has seen, or anyone signed in to an account whose family has a
 * subscriber (design doc 10.2: a subscription covers the whole family, and
 * there are no free families).
 */
import { currentAccount } from "./accountRoutes";
import { familyMemberAccounts, familyOf } from "./families";
import type { Env } from "./index";
import { activeSubscription, activeSubscriptionOfAccounts, linkAccountSubscription, limitsEnforced, ownerOf, type Subscription } from "./plans";
import type { Session } from "./tokens";

export interface Plus {
  subscription: Subscription;
  /** "family": another account in the family subscribes. */
  through: "own" | "family";
}

/** The accounts whose subscription this session shares: its family's, or its own. */
async function accountsSharing(env: Env, session: Session): Promise<{ account: string; accounts: string[] } | null> {
  if (!env.ACCOUNTS) return null;
  const account = await currentAccount(env.ACCOUNTS, session);
  if (!account) return null;
  const family = await familyOf(env.ACCOUNTS, account);
  return { account, accounts: family ? await familyMemberAccounts(env.ACCOUNTS, family.id) : [account] };
}

/** This session's Plus, if any. Remembers a subscribed device's account for its family. */
export async function plusFor(env: Env, session: Session, now = new Date()): Promise<Plus | null> {
  if (!env.USAGE) return null;
  const owner = await ownerOf(session);
  const own = await activeSubscription(env.USAGE, owner, now);
  const sharing = await accountsSharing(env, session);
  if (own) {
    if (sharing) await linkAccountSubscription(env.USAGE, owner, sharing.account, now);
    return { subscription: own, through: "own" };
  }
  if (!sharing) return null;
  const shared = await activeSubscriptionOfAccounts(env.USAGE, sharing.accounts, now);
  return shared ? { subscription: shared, through: "family" } : null;
}

/**
 * Creating a family and inviting into one need Plus. Off when the free
 * limits are (FREE_LIMITS = "false"), or there's no subscription database.
 */
export async function familyNeedsPlus(env: Env, session: Session): Promise<boolean> {
  if (!env.USAGE || !limitsEnforced(env)) return false;
  return (await plusFor(env, session)) === null;
}
