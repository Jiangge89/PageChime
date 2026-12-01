/**
 * Apple's DeviceCheck two bits: two booleans Apple keeps per device for this
 * developer account, which survive deleting and reinstalling the app.
 * PageChime uses bit 0 for "this month's free whole-book scans are used
 * up" (Apple also reports the month the bits were last set). Bit 1 is
 * unused.
 *
 * https://developer.apple.com/documentation/devicecheck/accessing-and-modifying-per-device-data
 *
 * Needs a DeviceCheck key from the Apple Developer account: the .p8 file's
 * contents in DEVICECHECK_PRIVATE_KEY and its key id in DEVICECHECK_KEY_ID.
 * Without them `deviceCheckClient` returns null and the free quota is kept
 * per install only, as before.
 */
import { fromBase64, textEncoder, toBase64Url } from "./encoding";

export type DeviceCheckEnvironment = "development" | "production";

export interface TwoBits {
  bit0: boolean;
  bit1: boolean;
  /** "YYYY-MM" (UTC) of the last update, or null if never set. */
  lastUpdate: string | null;
}

export interface DeviceCheck {
  query(deviceToken: string, environment: DeviceCheckEnvironment): Promise<TwoBits>;
  update(deviceToken: string, environment: DeviceCheckEnvironment, bits: { bit0: boolean; bit1: boolean }): Promise<void>;
}

export class DeviceCheckError extends Error {
  /** Apple's HTTP status, when it answered. */
  constructor(message: string, readonly status?: number) {
    super(message);
  }
}

const HOSTS: Record<DeviceCheckEnvironment, string> = {
  development: "https://api.development.devicecheck.apple.com",
  production: "https://api.devicecheck.apple.com",
};

/** The .p8 file's text (PEM, PKCS #8) as a signing key. */
async function importKey(pem: string): Promise<CryptoKey> {
  const der = fromBase64(pem.replace(/-----[A-Z ]+-----/g, "").replace(/\s+/g, ""));
  return crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
}

const segment = (value: unknown) => toBase64Url(textEncoder.encode(JSON.stringify(value)));

/** An ES256 JWT for Apple's device APIs: kid = key id, iss = team id. */
export async function deviceCheckJwt(params: { keyId: string; teamId: string; privateKey: string; nowSeconds?: number }) {
  const key = await importKey(params.privateKey);
  const input = `${segment({ alg: "ES256", kid: params.keyId })}.${segment({ iss: params.teamId, iat: params.nowSeconds ?? Math.floor(Date.now() / 1000) })}`;
  // WebCrypto's ECDSA signature is already r||s, which JWS wants.
  const signature = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, textEncoder.encode(input)));
  return `${input}.${toBase64Url(signature)}`;
}

/** Parses query_two_bits' answer; Apple says "Failed to find bit state" for a device it never saw. */
export function parseTwoBits(body: string): TwoBits {
  try {
    const value = JSON.parse(body) as Record<string, unknown>;
    return {
      bit0: value.bit0 === true,
      bit1: value.bit1 === true,
      lastUpdate: typeof value.last_update_time === "string" ? value.last_update_time : null,
    };
  } catch {
    return { bit0: false, bit1: false, lastUpdate: null };
  }
}

export function deviceCheckClient(params: {
  keyId?: string;
  privateKey?: string;
  teamId: string;
  fetcher?: typeof fetch;
}): DeviceCheck | null {
  if (!params.keyId || !params.privateKey || !params.teamId) return null;
  const { keyId, privateKey, teamId } = params;
  const fetcher = params.fetcher ?? ((input, init) => fetch(input, init));
  // Apple accepts a token for up to an hour; make a new one well before.
  let cached: { jwt: string; at: number } | null = null;
  const jwt = async () => {
    const now = Date.now();
    if (!cached || now - cached.at > 40 * 60 * 1000) cached = { jwt: await deviceCheckJwt({ keyId, teamId, privateKey }), at: now };
    return cached.jwt;
  };
  const call = async (environment: DeviceCheckEnvironment, path: string, body: Record<string, unknown>) => {
    const response = await fetcher(`${HOSTS[environment]}/v1/${path}`, {
      method: "POST",
      headers: { Authorization: `Bearer ${await jwt()}`, "Content-Type": "application/json" },
      body: JSON.stringify({ ...body, transaction_id: crypto.randomUUID(), timestamp: Date.now() }),
    });
    const text = await response.text();
    if (!response.ok) throw new DeviceCheckError(`DeviceCheck ${path} returned ${response.status}`, response.status);
    return text;
  };
  return {
    async query(deviceToken, environment) {
      return parseTwoBits(await call(environment, "query_two_bits", { device_token: deviceToken }));
    },
    async update(deviceToken, environment, bits) {
      await call(environment, "update_two_bits", { device_token: deviceToken, bit0: bits.bit0, bit1: bits.bit1 });
    },
  };
}
