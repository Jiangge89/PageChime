/**
 * Sign in with Apple, server side.
 *
 *   - Identity tokens (RS256 JWTs from the app) are checked against Apple's
 *     published keys: issuer, audience (the bundle ID), expiry, and a nonce
 *     that must be the SHA-256 of one of our own short-lived challenges, so a
 *     token can't be replayed later or from another app.
 *   - With a Sign in with Apple private key (.p8) configured, the one-time
 *     authorization code from sign-in is exchanged for a refresh token, kept
 *     encrypted, so deleting the account can revoke the app's access to the
 *     Apple ID (App Store guideline 5.1.1(v)).
 *
 * We ask Apple for no name or email and store neither: an account is known
 * only by a hash of Apple's per-team user ID.
 */
import { fromBase64, pemToDer, sha256, textEncoder, toBase64Url } from "./encoding";

export const APPLE_ISSUER = "https://appleid.apple.com";
export const APPLE_KEYS_URL = "https://appleid.apple.com/auth/keys";
export const APPLE_TOKEN_URL = "https://appleid.apple.com/auth/token";
export const APPLE_REVOKE_URL = "https://appleid.apple.com/auth/revoke";

/** Apple's keys are cached this long, and refetched at most this often for an unknown key ID. */
const KEYS_TTL_MS = 24 * 60 * 60 * 1000;
const KEYS_REFETCH_MS = 60 * 1000;
/** Clock skew allowed on the token's times. */
const SKEW_SECONDS = 60;

export class AppleAuthError extends Error {}

export interface AppleIdentity {
  /** Apple's user ID for this team: stable across the user's devices. */
  sub: string;
}

interface Jwk {
  kty: string;
  kid: string;
  alg?: string;
  n: string;
  e: string;
}

let keyCache: { keys: Map<string, CryptoKey>; fetchedAt: number } | null = null;

/** Test-only: forget Apple's cached keys. */
export function resetAppleKeyCache() {
  keyCache = null;
}

async function fetchKeys(now: number): Promise<Map<string, CryptoKey>> {
  const response = await fetch(APPLE_KEYS_URL);
  if (!response.ok) throw new AppleAuthError(`apple keys unavailable (${response.status})`);
  const { keys } = (await response.json()) as { keys?: Jwk[] };
  const imported = new Map<string, CryptoKey>();
  for (const jwk of keys ?? []) {
    if (jwk.kty !== "RSA" || typeof jwk.kid !== "string") continue;
    imported.set(
      jwk.kid,
      await crypto.subtle.importKey(
        "jwk",
        { kty: "RSA", n: jwk.n, e: jwk.e, alg: "RS256", ext: true },
        { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
        false,
        ["verify"],
      ),
    );
  }
  keyCache = { keys: imported, fetchedAt: now };
  return imported;
}

async function appleKey(kid: string, now: number): Promise<CryptoKey | undefined> {
  if (keyCache && now - keyCache.fetchedAt < KEYS_TTL_MS) {
    const known = keyCache.keys.get(kid);
    // Apple rotates keys; an unknown ID may be a new one.
    if (known || now - keyCache.fetchedAt < KEYS_REFETCH_MS) return known;
  }
  return (await fetchKeys(now)).get(kid);
}

function decodePart(part: string): Record<string, unknown> {
  try {
    const value = JSON.parse(new TextDecoder().decode(fromBase64(part)));
    if (typeof value === "object" && value !== null) return value;
  } catch {
    // fall through
  }
  throw new AppleAuthError("malformed token");
}

/** Hex SHA-256, what the app puts in the Apple ID request's nonce. */
export async function nonceFor(challenge: string): Promise<string> {
  return [...(await sha256(textEncoder.encode(challenge)))].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export async function verifyIdentityToken(
  token: string,
  expected: { audience: string; nonce: string },
  nowMs = Date.now(),
): Promise<AppleIdentity> {
  const parts = token.split(".");
  if (parts.length !== 3) throw new AppleAuthError("malformed token");
  const header = decodePart(parts[0]);
  const claims = decodePart(parts[1]);
  if (header.alg !== "RS256" || typeof header.kid !== "string") throw new AppleAuthError("unexpected algorithm");

  const key = await appleKey(header.kid, nowMs);
  if (!key) throw new AppleAuthError("unknown signing key");
  let signature: Uint8Array;
  try {
    signature = fromBase64(parts[2]);
  } catch {
    throw new AppleAuthError("malformed token");
  }
  const valid = await crypto.subtle.verify(
    "RSASSA-PKCS1-v1_5",
    key,
    signature,
    textEncoder.encode(`${parts[0]}.${parts[1]}`),
  );
  if (!valid) throw new AppleAuthError("bad signature");

  const now = Math.floor(nowMs / 1000);
  if (claims.iss !== APPLE_ISSUER) throw new AppleAuthError("wrong issuer");
  const audiences = Array.isArray(claims.aud) ? claims.aud : [claims.aud];
  if (!audiences.includes(expected.audience)) throw new AppleAuthError("wrong audience");
  if (typeof claims.exp !== "number" || claims.exp + SKEW_SECONDS < now) throw new AppleAuthError("token expired");
  if (typeof claims.iat === "number" && claims.iat - SKEW_SECONDS > now) throw new AppleAuthError("token from the future");
  if (claims.nonce !== expected.nonce) throw new AppleAuthError("wrong nonce");
  if (typeof claims.sub !== "string" || claims.sub.length === 0) throw new AppleAuthError("no subject");
  return { sub: claims.sub };
}

// MARK: - Token exchange and revocation (needs the .p8 key)

export interface AppleClientConfig {
  /** Contents of the Sign in with Apple .p8 key file. */
  privateKey: string;
  keyId: string;
  teamId: string;
  /** The bundle ID: the app's Sign in with Apple client ID. */
  clientId: string;
}

/** The ES256 JWT Apple wants as client_secret for /auth/token and /auth/revoke. */
export async function clientSecret(config: AppleClientConfig, nowMs = Date.now()): Promise<string> {
  const iat = Math.floor(nowMs / 1000);
  const encode = (value: unknown) => toBase64Url(textEncoder.encode(JSON.stringify(value)));
  const signingInput = `${encode({ alg: "ES256", kid: config.keyId })}.${encode({
    iss: config.teamId,
    iat,
    exp: iat + 300,
    aud: APPLE_ISSUER,
    sub: config.clientId,
  })}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToDer(config.privateKey),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  // WebCrypto signs as raw r||s, which is what JWS ES256 expects.
  const signature = new Uint8Array(
    await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, textEncoder.encode(signingInput)),
  );
  return `${signingInput}.${toBase64Url(signature)}`;
}

function form(values: Record<string, string>): RequestInit {
  return {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(values).toString(),
  };
}

/** Exchanges the sign-in authorization code for a refresh token; null if Apple says no. */
export async function exchangeCode(config: AppleClientConfig, code: string): Promise<string | null> {
  const response = await fetch(
    APPLE_TOKEN_URL,
    form({
      client_id: config.clientId,
      client_secret: await clientSecret(config),
      code,
      grant_type: "authorization_code",
    }),
  );
  if (!response.ok) {
    console.warn(`apple code exchange failed (${response.status})`);
    return null;
  }
  const body = (await response.json()) as { refresh_token?: unknown };
  return typeof body.refresh_token === "string" ? body.refresh_token : null;
}

export async function revokeToken(config: AppleClientConfig, refreshToken: string): Promise<boolean> {
  const response = await fetch(
    APPLE_REVOKE_URL,
    form({
      client_id: config.clientId,
      client_secret: await clientSecret(config),
      token: refreshToken,
      token_type_hint: "refresh_token",
    }),
  );
  if (!response.ok) console.warn(`apple revoke failed (${response.status})`);
  return response.ok;
}

// MARK: - Keeping the refresh token encrypted at rest

async function sealKey(secret: string): Promise<CryptoKey> {
  const raw = await sha256(textEncoder.encode(`apple-refresh-token:${secret}`));
  return crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt", "decrypt"]);
}

export async function sealToken(secret: string, token: string): Promise<string> {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const sealed = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, await sealKey(secret), textEncoder.encode(token));
  return `${toBase64Url(iv)}.${toBase64Url(new Uint8Array(sealed))}`;
}

/** Null if it can't be opened (e.g. TOKEN_SECRET changed). */
export async function openToken(secret: string, sealed: string): Promise<string | null> {
  const [iv, data] = sealed.split(".");
  if (!iv || !data) return null;
  try {
    const opened = await crypto.subtle.decrypt(
      { name: "AES-GCM", iv: fromBase64(iv) },
      await sealKey(secret),
      fromBase64(data),
    );
    return new TextDecoder().decode(opened);
  } catch {
    return null;
  }
}
