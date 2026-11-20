#!/usr/bin/env node
/**
 * Runs the whole-book analysis on the sample pages in test/fixtures/book
 * against a running backend (default: `npm run dev`), and prints what each
 * step found and how long it took. Token counts (the cost) are in the
 * worker's log as "overview tokens" / "page+picture tokens".
 *
 *   node scripts/measure-book.mjs [baseURL] [--no-pictures]
 *
 * The sample pages are our own renders (emoji pictures), not book scans.
 */
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

const args = process.argv.slice(2);
const base = args.find((a) => a.startsWith("http")) ?? "http://localhost:8787";
const pictures = !args.includes("--no-pictures");
const dir = new URL("../test/fixtures/book/", import.meta.url).pathname;

const names = readdirSync(dir).filter((f) => f.endsWith(".jpg")).sort().map((f) => f.slice(0, -4));
const pages = names.map((name) => ({
  name,
  text: readFileSync(join(dir, `${name}.txt`), "utf8"),
  image: readFileSync(join(dir, `${name}.jpg`)).toString("base64"),
}));

async function post(path, body, token) {
  const started = Date.now();
  const response = await fetch(base + path, {
    method: "POST",
    headers: { "Content-Type": "application/json", ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify(body),
  });
  const json = await response.json();
  if (!response.ok) throw new Error(`${path}: ${response.status} ${JSON.stringify(json)}`);
  return { json, ms: Date.now() - started };
}

const { json: session } = await post("/v1/dev-session", {});
const overview = await post("/v1/book/overview", { pages: pages.map((p) => p.text) }, session.token);
console.log(`overview (${overview.ms} ms):`, JSON.stringify(overview.json));

const results = await Promise.all(
  pages.map((page, i) =>
    post(
      "/v1/analyze-page",
      {
        text: page.text,
        context: i > 0 ? pages[i - 1].text.slice(-300) : "",
        next: pages[i + 1]?.text.slice(0, 200) ?? "",
        overview: overview.json.brief,
        pageNumber: i + 1,
        ...(pictures ? { image: page.image } : {}),
      },
      session.token,
    ),
  ),
);
results.forEach((r, i) => console.log(`${pages[i].name} (${r.ms} ms):`, JSON.stringify(r.json)));
