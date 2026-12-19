import { chromium } from "playwright";
import { mkdirSync } from "node:fs";

const outDir = new URL("../../build/screenshots/", import.meta.url).pathname;
mkdirSync(outDir, { recursive: true });
const base = "http://127.0.0.1:5182/";

const browser = await chromium.launch({
  headless: true,
  executablePath: process.env.CHROME_PATH || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
});
const errors = [];

async function pageFor(viewport, url) {
  const ctx = await browser.newContext({ viewport, deviceScaleFactor: 2 });
  const page = await ctx.newPage();
  page.on("pageerror", (e) => errors.push(`${url}: ${e.message}`));
  page.on("console", (m) => {
    if (m.type() === "error") errors.push(`${url}: ${m.text()}`);
  });
  await page.goto(url, { waitUntil: "networkidle" });
  await page.waitForSelector(".app-shell, .tray-popover, .widget-window-shell", { timeout: 8000 });
  await page.waitForTimeout(500);
  return { ctx, page };
}

async function setTheme(page, theme) {
  const current = await page.evaluate(() => document.documentElement.dataset.theme);
  if (current !== theme) {
    await page.click(".theme-toggle");
    await page.waitForTimeout(400);
  }
}

// Desktop pages, dark + light
for (const p of ["overview", "widgets", "providers", "lab", "settings", "sync"]) {
  const { ctx, page } = await pageFor({ width: 1440, height: 1000 }, `${base}?page=${p}`);
  await setTheme(page, "dark");
  await page.screenshot({ path: `${outDir}cross-${p}-desktop-dark.png`, fullPage: true });
  if (p === "overview" || p === "widgets" || p === "settings") {
    await setTheme(page, "light");
    await page.screenshot({ path: `${outDir}cross-${p}-desktop-light.png`, fullPage: true });
  }
  await ctx.close();
}

// Mobile overview + widgets
for (const p of ["overview", "widgets"]) {
  const { ctx, page } = await pageFor({ width: 390, height: 844 }, `${base}?page=${p}`);
  await setTheme(page, "dark");
  await page.screenshot({ path: `${outDir}cross-${p}-mobile-dark.png`, fullPage: true });
  await ctx.close();
}

// Tray popover
{
  const { ctx, page } = await pageFor({ width: 380, height: 560 }, `${base}?surface=tray`);
  await page.screenshot({ path: `${outDir}cross-tray-popover.png` });
  await ctx.close();
}

// Floating widget window (both themes, two layouts)
for (const [layout, theme] of [["pace-bars", "dark"], ["dual-tiles", "light"], ["twin-rings", "dark"], ["all-in-one", "light"]]) {
  const { ctx, page } = await pageFor({ width: 640, height: 420 }, `${base}?surface=widget&layout=${layout}&account=codex&theme=${theme}`);
  await page.screenshot({ path: `${outDir}cross-widget-${layout}-${theme}.png`, omitBackground: true });
  await ctx.close();
}

console.log(JSON.stringify({ errors }, null, 2));
await browser.close();
