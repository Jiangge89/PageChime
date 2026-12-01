/**
 * Builds App Store signed transactions (JWS) with a test certificate
 * authority shaped like Apple's: root <- WWDR intermediate (marker
 * 1.2.840.113635.100.6.2.1) <- leaf (marker 1.2.840.113635.100.6.11.1).
 */
import * as x509 from "@peculiar/x509";
import { textEncoder, toBase64, toBase64Url } from "../src/encoding";

x509.cryptoProvider.set(crypto);

const P384 = { name: "ECDSA", namedCurve: "P-384" } as const;
const P256 = { name: "ECDSA", namedCurve: "P-256" } as const;
const marker = (oid: string) => new x509.Extension(oid, false, new Uint8Array([0x05, 0x00]));

export interface StoreAuthority {
  rootDer: Uint8Array;
  root: x509.X509Certificate;
  intermediate: x509.X509Certificate;
  leaf: x509.X509Certificate;
  leafKeys: CryptoKeyPair;
}

export async function createStoreAuthority(options: { leafMarker?: boolean; intermediateMarker?: boolean } = {}): Promise<StoreAuthority> {
  const rootKeys = (await crypto.subtle.generateKey(P384, true, ["sign", "verify"])) as CryptoKeyPair;
  const root = await x509.X509CertificateGenerator.createSelfSigned({
    serialNumber: "11",
    name: "CN=Test Apple Root CA - G3",
    notBefore: new Date("2014-01-01"),
    notAfter: new Date("2039-01-01"),
    signingAlgorithm: { name: "ECDSA", hash: "SHA-384" },
    keys: rootKeys,
    extensions: [new x509.BasicConstraintsExtension(true, undefined, true)],
  });
  const intermediateKeys = (await crypto.subtle.generateKey(P384, true, ["sign", "verify"])) as CryptoKeyPair;
  const intermediate = await x509.X509CertificateGenerator.create({
    serialNumber: "12",
    subject: "CN=Test Apple Worldwide Developer Relations CA - G6",
    issuer: root.subject,
    notBefore: new Date("2020-01-01"),
    notAfter: new Date("2035-01-01"),
    signingAlgorithm: { name: "ECDSA", hash: "SHA-384" },
    publicKey: intermediateKeys.publicKey,
    signingKey: rootKeys.privateKey,
    extensions: [new x509.BasicConstraintsExtension(true, 0, true), ...(options.intermediateMarker === false ? [] : [marker("1.2.840.113635.100.6.2.1")])],
  });
  const leafKeys = (await crypto.subtle.generateKey(P256, true, ["sign", "verify"])) as CryptoKeyPair;
  const leaf = await x509.X509CertificateGenerator.create({
    serialNumber: "13",
    subject: "CN=Test Prod ECC Mac App Store and iTunes Store Receipt Signing",
    issuer: intermediate.subject,
    notBefore: new Date("2024-01-01"),
    notAfter: new Date("2030-01-01"),
    signingAlgorithm: { name: "ECDSA", hash: "SHA-384" },
    publicKey: leafKeys.publicKey,
    signingKey: intermediateKeys.privateKey,
    extensions: options.leafMarker === false ? [] : [marker("1.2.840.113635.100.6.11.1")],
  });
  return { rootDer: new Uint8Array(root.rawData), root, intermediate, leaf, leafKeys };
}

export const NOW = Date.parse("2026-11-29T12:00:00Z");

export function transactionPayload(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    transactionId: "2000000111",
    originalTransactionId: "2000000100",
    bundleId: "com.cliffdao.pagechime",
    productId: "com.cliffdao.pagechime.plus.monthly",
    type: "Auto-Renewable Subscription",
    environment: "Sandbox",
    purchaseDate: NOW - 86_400_000,
    expiresDate: NOW + 6 * 86_400_000,
    signedDate: NOW - 60_000,
    offerType: 1,
    ...overrides,
  };
}

/** Signs `payload` the way the App Store does (ES256, x5c chain in the header). */
export async function signTransaction(
  authority: StoreAuthority,
  payload: Record<string, unknown>,
  options: { chain?: x509.X509Certificate[]; key?: CryptoKey } = {},
): Promise<string> {
  const chain = options.chain ?? [authority.leaf, authority.intermediate, authority.root];
  const header = { alg: "ES256", x5c: chain.map((c) => toBase64(new Uint8Array(c.rawData))) };
  const input = `${toBase64Url(textEncoder.encode(JSON.stringify(header)))}.${toBase64Url(textEncoder.encode(JSON.stringify(payload)))}`;
  const signature = new Uint8Array(
    await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, options.key ?? authority.leafKeys.privateKey, textEncoder.encode(input)),
  );
  return `${input}.${toBase64Url(signature)}`;
}

/** Xcode's local StoreKit testing: one self-signed certificate. */
export async function signXcodeTransaction(payload: Record<string, unknown>): Promise<string> {
  const keys = (await crypto.subtle.generateKey(P256, true, ["sign", "verify"])) as CryptoKeyPair;
  const cert = await x509.X509CertificateGenerator.createSelfSigned({
    serialNumber: "21",
    name: "CN=StoreKit Testing in Xcode",
    notBefore: new Date("2024-01-01"),
    notAfter: new Date("2030-01-01"),
    signingAlgorithm: { name: "ECDSA", hash: "SHA-256" },
    keys,
  });
  return signTransaction({ leafKeys: keys } as StoreAuthority, { ...payload, environment: "Xcode" }, { chain: [cert], key: keys.privateKey });
}
