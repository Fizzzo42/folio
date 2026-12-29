// Browser smoke test of the Flutter web build, served through the Worker. Drives the app via its semantics tree.
import fs from "node:fs";
import assert from "node:assert/strict";
import worker from "../cloudflare/index.js";
import { assetsBinding, serve, launch, openPage, until } from "./harness.mjs";

assert.ok(fs.existsSync("build/web/main.dart.js"), "run npm run build first");
const env = { ASSETS: assetsBinding("build/web") };
const font = fs.readFileSync("assets/fonts/SourceSans3-Regular.ttf");
const srv = await serve((req) => worker.fetch(req, env));
const browser = await launch();

try {
  for (const kind of ["desktop", "mobile"]) {
    const t = await openPage(browser, kind, {
      timeout: 60000,
      context: { serviceWorkers: "block" },
      route: async (route, u) => {
        if (u.hostname !== "fonts.gstatic.com") return false;
        await route.fulfill({ status: 200, contentType: "font/ttf", body: font, headers: { "access-control-allow-origin": "*" } });
        return true;
      },
    });
    const { page } = t;
    const boot = async () => {
      await page.waitForSelector("flt-semantics-placeholder", { state: "attached" });
      await page.evaluate(() => document.querySelector("flt-semantics-placeholder").click());
      await page.waitForSelector("flt-semantics", { state: "attached" });
    };
    const find = (re) => page.locator("flt-semantics").getByText(re).or(page.getByLabel(re)).last();
    const btn = (re) => page.getByRole("button", { name: re }).or(page.getByRole("tab", { name: re })).or(page.getByRole("menuitem", { name: re })).first();
    const click = async (re) => { await btn(re).click(); await page.waitForTimeout(500); };
    const stored = (k) => page.evaluate((k) => localStorage.getItem("flutter." + k), k);
    try {
      await page.goto(srv.url + "/");
      assert.match(await page.title(), /folio/i);
      await boot();
      await click(/Continue/);
      await click(/Try the demo/);
      await find(/1,012\.65/).waitFor({ state: "attached" });
      assert.equal(await stored("folio.welcomed"), "true");
      await click(/^Activity/);
      await find(/shown once/).waitFor({ state: "attached" });
      await click(/^Insights/);
      await click(/Assets/);
      await find(/Statement of assets/).waitFor({ state: "attached" });
      await click(/^Home/);
      await find(/1,012\.65/).waitFor({ state: "attached" });
      await page.reload();
      await boot();
      await find(/1,012\.65/).waitFor({ state: "attached" });
      await until(() => stored("folio.session.v1"), "stored session");
      assert.equal(await btn(/Continue/).count(), 0, "welcome is not shown again");
      t.assertClean();
      console.log(kind, "ok");
    } catch (e) {
      console.error(await page.locator("body").ariaSnapshot().catch(() => ""), t.errors, t.external);
      throw e;
    } finally { await t.close(); }
  }
} finally { await browser.close(); await srv.close(); }
