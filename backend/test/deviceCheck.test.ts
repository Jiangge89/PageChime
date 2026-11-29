import { describe, expect, it } from "vitest";
import { deviceCheckClient, deviceCheckJwt, parseTwoBits } from "../src/deviceCheck";
import { fromBase64, textEncoder, toBase64 } from "../src/encoding";

async function p8(): Promise<{ pem: string; publicKey: CryptoKey }> {
  const keys = (await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"])) as CryptoKeyPair;
  const der = new Uint8Array((await crypto.subtle.exportKey("pkcs8", keys.privateKey)) as ArrayBuffer);
  const body = toBase64(der).replace(/(.{64})/g, "$1\n");
  return { pem: `-----BEGIN PRIVATE KEY-----\n${body}\n-----END PRIVATE KEY-----\n`, publicKey: keys.publicKey };
}

const decode = (segment: string) => JSON.parse(new TextDecoder().decode(fromBase64(segment)));

describe("DeviceCheck", () => {
  it("signs an ES256 token with the .p8 key", async () => {
    const { pem, publicKey } = await p8();
    const jwt = await deviceCheckJwt({ keyId: "KEY123", teamId: "TEAM123", privateKey: pem, nowSeconds: 1_800_000_000 });
    const [header, claims, signature] = jwt.split(".");
    expect(decode(header)).toEqual({ alg: "ES256", kid: "KEY123" });
    expect(decode(claims)).toEqual({ iss: "TEAM123", iat: 1_800_000_000 });
    const valid = await crypto.subtle.verify(
      { name: "ECDSA", hash: "SHA-256" },
      publicKey,
      fromBase64(signature),
      textEncoder.encode(`${header}.${claims}`),
    );
    expect(valid).toBe(true);
  });

  it("reads Apple's answers, including a device it never saw", () => {
    expect(parseTwoBits('{"bit0":true,"bit1":false,"last_update_time":"2026-11"}')).toEqual({ bit0: true, bit1: false, lastUpdate: "2026-11" });
    expect(parseTwoBits("Failed to find bit state")).toEqual({ bit0: false, bit1: false, lastUpdate: null });
  });

  it("is off without a key", () => {
    expect(deviceCheckClient({ teamId: "TEAM123" })).toBeNull();
    expect(deviceCheckClient({ keyId: "K", teamId: "TEAM123" })).toBeNull();
  });

  it("calls the right host with the device token", async () => {
    const { pem } = await p8();
    const calls: { url: string; body: Record<string, unknown>; auth: string }[] = [];
    const fetcher = (async (url: string, init: RequestInit) => {
      calls.push({ url, body: JSON.parse(init.body as string), auth: (init.headers as Record<string, string>).Authorization });
      return new Response(url.endsWith("query_two_bits") ? '{"bit0":false,"bit1":true,"last_update_time":"2026-10"}' : "");
    }) as unknown as typeof fetch;
    const client = deviceCheckClient({ keyId: "K", privateKey: pem, teamId: "TEAM123", fetcher })!;
    expect(await client.query("tok", "development")).toEqual({ bit0: false, bit1: true, lastUpdate: "2026-10" });
    await client.update("tok", "production", { bit0: true, bit1: true });
    expect(calls[0].url).toBe("https://api.development.devicecheck.apple.com/v1/query_two_bits");
    expect(calls[1].url).toBe("https://api.devicecheck.apple.com/v1/update_two_bits");
    expect(calls[1].body).toMatchObject({ device_token: "tok", bit0: true, bit1: true });
    expect(typeof calls[1].body.transaction_id).toBe("string");
    expect(typeof calls[1].body.timestamp).toBe("number");
    expect(calls[0].auth).toMatch(/^Bearer .+\..+\..+$/);
  });

  it("reports Apple refusing", async () => {
    const { pem } = await p8();
    const fetcher = (async () => new Response("Missing or badly formatted authorization token", { status: 401 })) as unknown as typeof fetch;
    const client = deviceCheckClient({ keyId: "K", privateKey: pem, teamId: "TEAM123", fetcher })!;
    await expect(client.query("tok", "production")).rejects.toThrow(/401/);
  });
});
