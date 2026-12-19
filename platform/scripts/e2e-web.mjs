import { chromium } from "playwright";
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { existsSync } from "node:fs";
import { extname, join, normalize, resolve } from "node:path";

const dist = resolve(import.meta.dirname, "../web/dist");
const port = 5190;
const mime = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".svg": "image/svg+xml",
  ".json": "application/json",
  ".webmanifest": "application/manifest+json",
  ".png": "image/png",
};

const server = createServer(async (req, res) => {
  try {
    const urlPath = decodeURIComponent((req.url || "/").split("?")[0]);
    let rel = normalize(urlPath === "/" ? "/index.html" : urlPath).replace(/^(\.\.[/\\])+/, "");
    let file = join(dist, rel);
    if (!file.startsWith(dist)) throw new Error("path escape");
    if (!existsSync(file)) file = join(dist, "index.html");
    const body = await readFile(file);
    res.writeHead(200, { "content-type": mime[extname(file)] || "application/octet-stream" });
    res.end(body);
  } catch (err) {
    res.writeHead(404);
    res.end(String(err));
  }
});

await new Promise((r) => server.listen(port, "127.0.0.1", r));
const base = `http://127.0.0.1:${port}/`;
const browser = await chromium.launch({
  headless: true,
  executablePath: process.env.CHROME_PATH || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
});

const checks = [];
function check(name, condition, detail = "") {
  if (!condition) throw new Error(`FAILED: ${name}${detail ? ` — ${detail}` : ""}`);
  checks.push(name);
}

try {
  const context = await browser.newContext({ viewport: { width: 1360, height: 960 } });
  const page = await context.newPage();
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  page.on("console", (m) => {
    if (m.type() === "error" && !m.text().includes("Failed to load resource")) errors.push(m.text());
  });
  await page.route("https://openrouter.ai/**", (route) => route.fulfill({ status: 401, contentType: "application/json", body: '{"error":"test"}' }));
  await page.route("https://api.github.com/**", (route) => route.fulfill({ status: 401, contentType: "application/json", body: "{}" }));
  await page.route("https://api.anthropic.com/**", (route) => route.fulfill({ status: 401, contentType: "application/json", body: "{}" }));

  // 1. Cold boot shows demo data + 3 primary account cards
  await page.goto(base, { waitUntil: "networkidle" });
  await page.waitForSelector(".app-shell");
  await page.waitForTimeout(300);
  check("boots with demo data", (await page.locator(".demo-pill").count()) > 0);
  check("demo overview shows 3 accounts", (await page.locator(".account-card").count()) === 3);

  // 2. PWA assets
  const manifestRes = await page.request.get(`${base}manifest.webmanifest`);
  const manifest = await manifestRes.json();
  check("manifest is valid", manifestRes.status() === 200 && manifest.name === "AgentPace" && manifest.display === "standalone");
  const swRes = await page.request.get(`${base}sw.js`);
  check("service worker served", swRes.status() === 200 && (await swRes.text()).includes("agentpace-shell"));
  for (const icon of manifest.icons.map((i) => i.src.replace(/^\.\//, ""))) {
    const r = await page.request.get(`${base}${icon}`);
    check(`icon ${icon} exists`, r.status() === 200);
  }

  // 3. Manual usage entry for Gemini produces live quota
  await page.click('.nav-item:has-text("Providers")');
  await page.waitForSelector(".provider-card");
  const gemini = page.locator(".provider-card").nth(3);
  check("Gemini card positioned at index 3", (await gemini.locator(".account-identity strong").first().textContent()) === "Gemini");
  await gemini.locator("summary").click();
  const sliders = gemini.locator('input[type="range"]');
  await sliders.nth(0).evaluate((el) => {
    el.value = "63";
    el.dispatchEvent(new Event("input", { bubbles: true }));
  });
  await sliders.nth(1).evaluate((el) => {
    el.value = "41";
    el.dispatchEvent(new Event("input", { bubbles: true }));
  });
  await page.waitForTimeout(350);
  check("manual usage summary updates", (await gemini.locator("summary").textContent()).includes("63% session"));
  await page.click('button:has-text("Refresh all")');
  await page.waitForTimeout(700);
  const stateAfterManual = await page.evaluate(() => JSON.parse(localStorage.getItem("agentpace.state.v1")));
  check("manual usage fetched as live data", stateAfterManual.lastQuotas.length === 1 && stateAfterManual.lastQuotas[0].provider === "gemini");
  check("manual usage result source", stateAfterManual.lastResults.find((r) => r.provider === "gemini")?.source === "In-app usage");

  await page.click('.nav-item:has-text("Overview")');
  await page.waitForTimeout(350);
  check("demo pill replaced by live data", (await page.locator(".demo-pill").count()) === 0);
  const gemCard = page.locator(".account-card", { hasText: "Gemini" });
  check("Gemini overview card visible", (await gemCard.count()) === 1);
  check("Gemini session percent is 63%", (await gemCard.locator(".metric-value-row strong").first().textContent()) === "63%");

  // 4. OpenRouter key stored in browser-local secret store and removable
  await page.click('.nav-item:has-text("Providers")');
  const openrouter = page.locator(".provider-card").nth(7);
  await openrouter.locator('input[type="password"]').fill("sk-or-e2e-test");
  await openrouter.locator('button:has-text("Save key")').click();
  await page.waitForTimeout(700);
  const storedSecret = await page.evaluate(() => localStorage.getItem("agentpace.secret.agentpace.openrouter.openrouter"));
  check("OpenRouter key stored locally", storedSecret === "sk-or-e2e-test");
  await openrouter.locator('button:has-text("Remove")').click();
  await page.waitForTimeout(500);
  const removedSecret = await page.evaluate(() => localStorage.getItem("agentpace.secret.agentpace.openrouter.openrouter"));
  check("OpenRouter key removed", removedSecret === null);

  // 5. Widgets page layout switching and header toggle via preset
  await page.click('.nav-item:has-text("Widgets")');
  await page.waitForSelector(".widget-preview-col");
  check("pace bars gallery renders", (await page.locator(".widget-pace-bars").count()) >= 2);
  await page.click('.layout-option:has-text("Twin Rings")');
  await page.waitForTimeout(200);
  check("twin rings layout renders", (await page.locator(".widget-twin-rings").count()) >= 2);
  await page.click('button:has-text("Detailed")');
  await page.waitForTimeout(250);
  check("detailed preset adds header text", (await page.locator(".widget-header-text").count()) > 0);
  check("detailed preset adds pace pills", (await page.locator(".pace-pill").count()) > 0);

  // 6. Pacing lab reflects slider changes
  await page.click('.nav-item:has-text("Pacing Lab")');
  await page.waitForSelector(".lab-grid");
  const labSliders = page.locator('.lab-controls input[type="range"]');
  await labSliders.nth(0).evaluate((el) => {
    el.value = "15";
    el.dispatchEvent(new Event("input", { bubbles: true }));
  });
  await labSliders.nth(1).evaluate((el) => {
    el.value = "65";
    el.dispatchEvent(new Event("input", { bubbles: true }));
  });
  await page.waitForTimeout(250);
  const readout = await page.locator(".lab-readout").textContent();
  check("pacing lab shows session deficit", readout.includes("15% left") && readout.includes("over pace"), readout);

  // 7. Snapshot export and import round trip
  await page.click('.nav-item:has-text("Snapshot Sync")');
  await page.waitForSelector(".sync-grid");
  const exported = await page.locator(".json-preview").textContent();
  const exportedDto = JSON.parse(exported);
  check("exported snapshot schema", exportedDto.schemaVersion === 1 && exportedDto.providers.length === 1 && exportedDto.providers[0].provider === "gemini");
  check("exported snapshot is zero-PII", !JSON.stringify(exportedDto).includes("sk-or") && !JSON.stringify(exportedDto).includes("e2e-test"));
  await page.fill(".import-area", "{bad json");
  await page.click('button:has-text("Import snapshot")');
  await page.waitForTimeout(150);
  check("invalid import rejected", (await page.locator(".error-text").count()) === 1);
  await page.fill(".import-area", exported);
  await page.click('button:has-text("Import snapshot")');
  await page.waitForTimeout(350);
  check("valid snapshot imported", (await page.locator(".toast").textContent()).includes("Imported 1 account"));

  // 8. Theme persistence across reload, manual state preserved
  await page.click(".theme-toggle");
  await page.waitForTimeout(450);
  check("light theme applied", (await page.evaluate(() => document.documentElement.dataset.theme)) === "light");
  await page.reload({ waitUntil: "networkidle" });
  await page.waitForSelector(".app-shell");
  await page.waitForTimeout(350);
  check("light theme persisted", (await page.evaluate(() => document.documentElement.dataset.theme)) === "light");
  const persisted = await page.evaluate(() => JSON.parse(localStorage.getItem("agentpace.state.v1")));
  check("manual usage persisted after reload", persisted.inAppUsage.gemini?.sessionLeft === 63 && persisted.theme === "light");
  await page.click(".theme-toggle");
  await page.waitForTimeout(300);

  // 9. Settings page toggles and reset
  await page.click('.nav-item:has-text("Settings")');
  await page.waitForSelector(".preset-cards");
  await page.click('.preset-card:has-text("Minimal")');
  await page.waitForTimeout(200);
  const minimalState = await page.evaluate(() => JSON.parse(localStorage.getItem("agentpace.state.v1")));
  check("settings preset persisted", minimalState.settings.showHeaderTitle === true);

  // 10. Tray and widget surfaces load cleanly
  const tray = await context.newPage();
  await tray.goto(`${base}?surface=tray`, { waitUntil: "networkidle" });
  await tray.waitForSelector(".tray-popover");
  check("tray popover renders persisted account", (await tray.locator(".tray-row").count()) === 1);
  await tray.close();

  const widget = await context.newPage();
  await widget.goto(`${base}?surface=widget&layout=twin-rings&account=gemini&theme=dark`, { waitUntil: "networkidle" });
  await widget.waitForSelector(".widget-window-shell");
  await widget.waitForTimeout(350);
  check("floating widget surface renders", (await widget.locator(".widget-twin-rings").count()) === 1);
  await widget.close();

  check("no uncaught page errors", errors.length === 0, errors.join("; "));
  console.log(JSON.stringify({ ok: true, checks: checks.length, names: checks }, null, 2));
} finally {
  await browser.close();
  server.close();
}
