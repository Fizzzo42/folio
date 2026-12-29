import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import worker from "../cloudflare/index.js";

const get = (p, init = {}) => worker.fetch(new Request("https://folio.test" + p), {
  ASSETS: { fetch: async () => new Response("body", { headers: { "content-type": "application/octet-stream", etag: "x" }, ...init }) },
});

test("content types are derived from the path", async () => {
  const cases = { "/": "text/html; charset=utf-8", "/index.html": "text/html; charset=utf-8", "/main.dart.js": "text/javascript; charset=utf-8",
    "/canvaskit/canvaskit.wasm": "application/wasm", "/manifest.json": "application/json", "/a.PNG": "image/png", "/f.ttf": "font/ttf",
    "/f.otf": "font/otf", "/r.csv": "text/csv; charset=utf-8", "/s.xml": "application/xml" };
  for (const [p, type] of Object.entries(cases)) {
    const r = await get(p);
    assert.equal(r.headers.get("content-type"), type, p);
    assert.equal(r.headers.get("cache-control"), "public, max-age=0, must-revalidate");
    assert.equal(r.headers.get("etag"), "x");
    assert.equal(await r.text(), "body");
  }
});

test("unknown paths pass through and status is kept", async () => {
  for (const p of ["/version", "/a.bin"]) assert.equal((await get(p)).headers.get("content-type"), "application/octet-stream");
  assert.equal((await get("/missing.js", { status: 404 })).status, 404);
});

test("web manifest icons and bundled assets exist", () => {
  const m = JSON.parse(fs.readFileSync("web/manifest.json", "utf8"));
  for (const i of m.icons) assert.ok(fs.existsSync("web/" + i.src), i.src);
  const spec = fs.readFileSync("pubspec.yaml", "utf8").split("\n").filter((l) => !l.trim().startsWith("#")).join("\n");
  const assets = [...spec.matchAll(/(?:-|asset:)\s+(assets\/\S+)/g)].map((x) => x[1]);
  assert.ok(assets.length > 5);
  for (const a of assets) assert.ok(fs.existsSync(a), a);
});
