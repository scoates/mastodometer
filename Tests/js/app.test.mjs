// Tests the `Popular` functions in Sources/MastodometerWeb/AppScript.swift.
// Run with: nix-shell -p nodejs --run 'node --test Tests/js/app.test.mjs'
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { Script, createContext } from "node:vm";

/** The script between the Swift raw string's delimiters, with its indent removed. */
function loadPopular() {
  const swift = readFileSync(new URL("../../Sources/MastodometerWeb/AppScript.swift", import.meta.url), "utf8");
  const start = swift.indexOf('#"""\n') + 5;
  const end = swift.indexOf('\n        """#');
  const source = swift.slice(start, end).split("\n").map((line) => line.replace(/^ {8}/, "")).join("\n");
  const module = { exports: {} };
  const context = createContext({ module, URL, parseInt, Array, Math, String, JSON });
  new Script(source).runInContext(context);
  return context.module.exports;
}

const Popular = loadPopular();

function status(id, favourites = 0, reblogs = 0) {
  return { id: String(id), url: `https://scoat.es/@sean/${id}`, created_at: "", content: `<p>${id}</p>`, favourites_count: favourites, reblogs_count: reblogs };
}

/** A server whose pages hold `perPage` posts, newest first, with a Link to the next. */
function server({ total, perPage = 40, remaining = () => 300, failAt = null, linkHost = "scoat.es" }) {
  const requests = [];
  const fetch = async (url) => {
    requests.push(url);
    const page = requests.length;
    if (page === failAt) { throw new Error("network"); }
    const offset = Number(new URL(url).searchParams.get("offset") ?? 0);
    const items = [];
    for (let id = total - offset; id > Math.max(total - offset - perPage, 0); id--) { items.push(status(id)); }
    const next = offset + perPage < total ? `<https://${linkHost}/api?offset=${offset + perPage}>; rel="next"` : null;
    const headers = new Map([["link", next], ["x-ratelimit-remaining", String(remaining(page))]]);
    return { ok: true, json: async () => items, headers: { get: (name) => headers.get(name.toLowerCase()) ?? null } };
  };
  return { fetch, requests };
}

function collect(fetch, overrides = {}) {
  return Popular.collect({
    fetch,
    firstURL: "https://scoat.es/api?offset=0",
    host: "scoat.es",
    limit: 2000,
    minRemaining: 50,
    shouldStop: () => false,
    onProgress: () => {},
    ...overrides,
  });
}

test("follows Link to the last page", async () => {
  const { fetch, requests } = server({ total: 100 });
  const result = await collect(fetch);
  assert.equal(result.stopped, "complete");
  assert.equal(result.posts.length, 100);
  assert.equal(requests.length, 3);
});

test("stops at the limit without fetching more", async () => {
  const { fetch, requests } = server({ total: 1000 });
  const result = await collect(fetch, { limit: 100 });
  assert.equal(result.stopped, "limit");
  assert.equal(result.posts.length, 100);
  assert.equal(requests.length, 3);
});

test("stops when the rate limit runs low", async () => {
  const { fetch, requests } = server({ total: 1000, remaining: (page) => 300 - page * 100 });
  const result = await collect(fetch);
  assert.equal(result.stopped, "rateLimit");
  assert.equal(requests.length, 3);
});

test("won't follow a Link to another host", async () => {
  const { fetch, requests } = server({ total: 100, linkHost: "evil.example" });
  const result = await collect(fetch);
  assert.equal(requests.length, 1);
  assert.equal(result.posts.length, 40);
});

test("reports a failed first page and a failed later page", async () => {
  assert.equal((await collect(server({ total: 100, failAt: 1 }).fetch)).stopped, "failed");
  const later = await collect(server({ total: 100, failAt: 2 }).fetch);
  assert.equal(later.stopped, "error");
  assert.equal(later.posts.length, 40);
});

test("stops when asked", async () => {
  let pages = 0;
  const { fetch } = server({ total: 1000 });
  const result = await collect(fetch, { onProgress: () => { pages++; }, shouldStop: () => pages >= 2 });
  assert.equal(result.stopped, "stopped");
  assert.equal(result.posts.length, 80);
});

test("ranks like the server: most first, ties newest first", () => {
  const posts = [status(5, 1), status(4, 3), status(3, 3), status(2, 9), status(1, 0)];
  const picked = Popular.select(posts, "favourites", 4, false, 3, 500);
  assert.deepEqual(picked.listed.map((post) => post.id), ["2", "4", "3"]);
  assert.equal(picked.examined, 4);
  assert.deepEqual(Popular.select(posts, "date", 10, true, 3, 500).listed.map((post) => post.id), ["5", "4", "3", "2", "1"]);
});

test("trims stored posts that can't reach a list", () => {
  // Newest first: 6 has the most boosts, 2 the most favourites.
  const posts = [status(6, 0, 9), status(5), status(4), status(3), status(2, 8, 0), status(1)];
  const stored = Popular.trimmed(posts, 2);
  const full = stored.filter((post) => !post.trimmed).map((post) => post.id);
  assert.deepEqual(full.sort(), ["2", "5", "6"]);
  assert.equal(stored[3].content, undefined);
  assert.equal(stored[3].favourites_count, 0);
  assert.equal(stored.length, posts.length);
});

test("keeps only the fields the list needs", () => {
  const full = { ...status(7, 2, 1), account: { id: "x" }, media_attachments: [1, 2, 3, 4, 5].map((n) => ({ type: "image", url: `https://cdn/${n}`, meta: {} })) };
  const compact = Popular.compact(full);
  assert.equal(compact.account, undefined);
  assert.equal(compact.media_attachments.length, 4);
  assert.equal(compact.media_attachments[0].meta, undefined);
});
