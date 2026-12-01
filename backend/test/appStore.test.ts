import { beforeAll, describe, expect, it } from "vitest";
import { APPLE_ROOT_CA_G3_PEM } from "../src/appleRoot";
import { TransactionError, verifyTransaction } from "../src/appStore";
import { parseCertificate } from "../src/der";
import { pemToDer, sha256, toBase64Url, textEncoder } from "../src/encoding";
import { createStoreAuthority, NOW, signTransaction, signXcodeTransaction, transactionPayload, type StoreAuthority } from "./storeHelpers";

let authority: StoreAuthority;

beforeAll(async () => {
  authority = await createStoreAuthority();
});

const options = () => ({ rootCertificate: authority.rootDer, bundleId: "com.cliffdao.pagechime" });

async function rejected(jws: string, message: RegExp, extra: Record<string, unknown> = {}) {
  await expect(verifyTransaction(jws, { ...options(), ...extra })).rejects.toThrow(message);
  await expect(verifyTransaction(jws, { ...options(), ...extra })).rejects.toBeInstanceOf(TransactionError);
}

describe("App Store transactions", () => {
  it("ships Apple Root CA - G3", async () => {
    const der = pemToDer(APPLE_ROOT_CA_G3_PEM);
    const fingerprint = [...(await sha256(der))].map((b) => b.toString(16).padStart(2, "0")).join("");
    expect(fingerprint).toBe("63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179");
    expect(parseCertificate(der).curve).toBe("1.3.132.0.34");
  });

  it("accepts a transaction signed through the App Store chain", async () => {
    const transaction = await verifyTransaction(await signTransaction(authority, transactionPayload()), options());
    expect(transaction).toMatchObject({
      originalTransactionId: "2000000100",
      productId: "com.cliffdao.pagechime.plus.monthly",
      environment: "Sandbox",
      expiresDate: NOW + 6 * 86_400_000,
      offerType: 1,
      revocationDate: null,
    });
  });

  it("also accepts the chain without the root, checked against the trusted root", async () => {
    const jws = await signTransaction(authority, transactionPayload(), { chain: [authority.leaf, authority.intermediate] });
    await expect(verifyTransaction(jws, options())).resolves.toBeTruthy();
  });

  it("rejects a chain from another authority", async () => {
    const other = await createStoreAuthority();
    await rejected(await signTransaction(other, transactionPayload()), /untrusted root/);
    await rejected(await signTransaction(other, transactionPayload(), { chain: [other.leaf, other.intermediate] }), /chain invalid/);
  });

  it("rejects certificates without Apple's markers", async () => {
    const noLeafMarker = await createStoreAuthority({ leafMarker: false });
    await rejected(await signTransaction(noLeafMarker, transactionPayload()), /leaf/, { rootCertificate: noLeafMarker.rootDer });
    const noIntermediateMarker = await createStoreAuthority({ intermediateMarker: false });
    await rejected(await signTransaction(noIntermediateMarker, transactionPayload()), /intermediate/, {
      rootCertificate: noIntermediateMarker.rootDer,
    });
  });

  it("rejects a tampered payload or signature", async () => {
    const jws = await signTransaction(authority, transactionPayload());
    const [header, , signature] = jws.split(".");
    const forged = toBase64Url(textEncoder.encode(JSON.stringify(transactionPayload({ expiresDate: NOW + 1e12 }))));
    await rejected(`${header}.${forged}.${signature}`, /signature invalid/);
    await rejected(`${header}.${jws.split(".")[1]}.${signature.slice(0, -4)}AAAA`, /signature invalid/);
    await rejected("not.a.jws", /malformed/);
    await rejected("abc", /malformed/);
  });

  it("rejects another app's transaction and certificates not valid when it was signed", async () => {
    await rejected(await signTransaction(authority, transactionPayload({ bundleId: "com.other.app" })), /another app/);
    await rejected(await signTransaction(authority, transactionPayload({ signedDate: Date.parse("2031-01-01") })), /not valid/);
  });

  it("accepts Xcode's local test transactions only when allowed", async () => {
    const jws = await signXcodeTransaction(transactionPayload());
    await rejected(jws, /Xcode/);
    const transaction = await verifyTransaction(jws, { ...options(), allowXcode: true });
    expect(transaction.environment).toBe("Xcode");
  });

  it("reads a refund", async () => {
    const jws = await signTransaction(authority, transactionPayload({ revocationDate: NOW - 1000 }));
    expect((await verifyTransaction(jws, options())).revocationDate).toBe(NOW - 1000);
  });
});
