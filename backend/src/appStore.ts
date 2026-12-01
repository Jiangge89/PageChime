/**
 * Verifies App Store signed transactions (StoreKit 2 `Transaction.jwsRepresentation`),
 * the way Apple's App Store Server Library does without online checks:
 * the x5c chain is leaf <- Apple WWDR intermediate <- Apple Root CA - G3,
 * each certificate carries Apple's marker extension, the chain is valid at
 * the time the transaction was signed, and the leaf key signs the JWS (ES256).
 *
 * Transactions made in Xcode's local StoreKit testing are signed with a
 * self-signed Xcode certificate instead; they're only accepted when the
 * caller allows them (local development).
 */
import { OID, parseCertificate, verifySignedBy, type Certificate } from "./der";
import { equalBytes, fromBase64, textEncoder } from "./encoding";

export class TransactionError extends Error {}

/** Marker extensions Apple puts on the certificates that sign App Store data. */
const APPLE_LEAF_OID = "1.2.840.113635.100.6.11.1";
const APPLE_INTERMEDIATE_OID = "1.2.840.113635.100.6.2.1";

export type StoreEnvironment = "Production" | "Sandbox" | "Xcode";

/** The fields of a JWSTransactionDecodedPayload we use. */
export interface VerifiedTransaction {
  transactionId: string;
  originalTransactionId: string;
  bundleId: string;
  productId: string;
  type: string;
  environment: StoreEnvironment;
  purchaseDate: number;
  /** Milliseconds since epoch; subscriptions only. */
  expiresDate: number | null;
  revocationDate: number | null;
  signedDate: number;
  /** 1 = introductory offer (the free trial). */
  offerType: number | null;
  /** UUID the app set at purchase; links the purchase to an account later. */
  appAccountToken: string | null;
}

export interface VerifyOptions {
  /** Apple Root CA - G3 (DER), or a test root. */
  rootCertificate: Uint8Array;
  bundleId: string;
  /** Accept Xcode's locally signed test transactions (development only). */
  allowXcode?: boolean;
}

function decodeSegment(segment: string): Record<string, unknown> {
  try {
    const value = JSON.parse(new TextDecoder().decode(fromBase64(segment)));
    if (typeof value === "object" && value !== null) return value;
  } catch {
    // Reported below.
  }
  throw new TransactionError("malformed JWS");
}

function certificate(base64: unknown, label: string): Certificate {
  if (typeof base64 !== "string") throw new TransactionError(`missing ${label} certificate`);
  try {
    return parseCertificate(fromBase64(base64));
  } catch {
    throw new TransactionError(`${label} certificate could not be parsed`);
  }
}

function within(cert: Certificate, at: Date): boolean {
  return at >= cert.notBefore && at <= cert.notAfter;
}

async function verifySignature(cert: Certificate, signingInput: string, signature: Uint8Array): Promise<boolean> {
  if (cert.curve !== OID.p256 || signature.length !== 64) return false;
  try {
    const key = await crypto.subtle.importKey("spki", cert.spki, { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
    return await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, signature, textEncoder.encode(signingInput));
  } catch {
    return false;
  }
}

const numberOrNull = (value: unknown) => (typeof value === "number" && Number.isFinite(value) ? value : null);
const text = (value: unknown) => (typeof value === "string" ? value : typeof value === "number" ? String(value) : "");

/**
 * Checks a JWS the App Store signed: its certificate chain up to the
 * trusted root (Xcode's own certificate when allowed), valid at
 * `signedDate`, and its signature. Returns the payload.
 */
async function verifyAppleJWS(
  jws: string,
  options: VerifyOptions,
  read: (payload: Record<string, unknown>) => { environment: unknown; signedDate: unknown },
): Promise<{ payload: Record<string, unknown>; environment: StoreEnvironment; signedDate: number }> {
  const parts = jws.split(".");
  if (parts.length !== 3) throw new TransactionError("malformed JWS");
  const header = decodeSegment(parts[0]);
  const payload = decodeSegment(parts[1]);
  if (header.alg !== "ES256") throw new TransactionError("unexpected algorithm");
  const x5c = header.x5c;
  if (!Array.isArray(x5c) || x5c.length === 0) throw new TransactionError("missing certificate chain");

  const { environment, signedDate: signed } = read(payload);
  if (environment !== "Production" && environment !== "Sandbox" && environment !== "Xcode") {
    throw new TransactionError("unknown environment");
  }
  const signedDate = numberOrNull(signed);
  if (signedDate === null) throw new TransactionError("missing signedDate");
  const at = new Date(signedDate);
  const leaf = certificate(x5c[0], "leaf");
  let signature: Uint8Array;
  try {
    signature = fromBase64(parts[2]);
  } catch {
    throw new TransactionError("malformed signature");
  }

  if (environment === "Xcode") {
    // Xcode signs with its own certificate; nothing chains to Apple.
    if (!options.allowXcode) throw new TransactionError("Xcode transactions are not accepted here");
  } else {
    if (x5c.length < 2) throw new TransactionError("certificate chain too short");
    const intermediate = certificate(x5c[1], "intermediate");
    let root: Certificate;
    try {
      root = parseCertificate(options.rootCertificate);
    } catch {
      throw new TransactionError("trusted root could not be parsed");
    }
    // A root sent along must be ours; either way the intermediate must be
    // signed by the trusted root, not by whatever the JWS brought.
    if (x5c.length > 2 && !equalBytes(certificate(x5c[2], "root").der, root.der)) {
      throw new TransactionError("untrusted root");
    }
    if (!leaf.extensions.has(APPLE_LEAF_OID)) throw new TransactionError("leaf is not an App Store certificate");
    if (!intermediate.extensions.has(APPLE_INTERMEDIATE_OID)) {
      throw new TransactionError("intermediate is not an Apple WWDR certificate");
    }
    for (const cert of [leaf, intermediate, root]) {
      if (!within(cert, at)) throw new TransactionError("certificate not valid when the transaction was signed");
    }
    if (!(await verifySignedBy(intermediate, root)) || !(await verifySignedBy(leaf, intermediate))) {
      throw new TransactionError("certificate chain invalid");
    }
  }
  if (!(await verifySignature(leaf, `${parts[0]}.${parts[1]}`, signature))) {
    throw new TransactionError("signature invalid");
  }

  return { payload, environment, signedDate };
}

export async function verifyTransaction(jws: string, options: VerifyOptions): Promise<VerifiedTransaction> {
  const { payload, environment, signedDate } = await verifyAppleJWS(jws, options, (p) => ({ environment: p.environment, signedDate: p.signedDate }));
  const transaction: VerifiedTransaction = {
    transactionId: text(payload.transactionId),
    originalTransactionId: text(payload.originalTransactionId),
    bundleId: text(payload.bundleId),
    productId: text(payload.productId),
    type: text(payload.type),
    environment,
    purchaseDate: numberOrNull(payload.purchaseDate) ?? 0,
    expiresDate: numberOrNull(payload.expiresDate),
    revocationDate: numberOrNull(payload.revocationDate),
    signedDate,
    offerType: numberOrNull(payload.offerType),
    appAccountToken: typeof payload.appAccountToken === "string" ? payload.appAccountToken : null,
  };
  if (transaction.bundleId !== options.bundleId) throw new TransactionError("transaction is for another app");
  if (!transaction.originalTransactionId || !transaction.productId) throw new TransactionError("transaction incomplete");
  return transaction;
}

/** An App Store Server Notification (V2), verified, with its transaction. */
export interface VerifiedNotification {
  type: string;
  subtype: string | null;
  transaction: VerifiedTransaction | null;
}

/**
 * Verifies a notification's signedPayload (the same chain as a
 * transaction) and the transaction inside it.
 */
export async function verifyNotification(signedPayload: string, options: VerifyOptions): Promise<VerifiedNotification> {
  const dataOf = (p: Record<string, unknown>) => (typeof p.data === "object" && p.data !== null ? (p.data as Record<string, unknown>) : {});
  const { payload } = await verifyAppleJWS(signedPayload, options, (p) => ({ environment: dataOf(p).environment, signedDate: p.signedDate }));
  const data = dataOf(payload);
  if (data.bundleId !== options.bundleId) throw new TransactionError("notification is for another app");
  const type = text(payload.notificationType);
  if (!type) throw new TransactionError("notification has no type");
  const signedTransaction = data.signedTransactionInfo;
  return {
    type,
    subtype: typeof payload.subtype === "string" ? payload.subtype : null,
    transaction: typeof signedTransaction === "string" ? await verifyTransaction(signedTransaction, options) : null,
  };
}
