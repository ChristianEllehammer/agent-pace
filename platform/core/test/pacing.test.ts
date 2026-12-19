import test from "node:test";
import assert from "node:assert/strict";
import {
  makeWindow,
  effectiveTimeLeftPercent,
  countdownString,
  formatDuration,
  formattedReset,
  forecastSummary,
  paceBadgeLong,
  paceBadgeShort,
  resetClockString,
  signedPaceDeltaString,
  workdayTickFractions,
  paceDelta,
  defaultSettings,
  decodeSettings,
  loadAccounts,
  defaultAccount,
  addAccount,
  removeAccount,
  sortAccounts,
  encodeNormalized,
  decodeNormalized,
  demoSnapshot,
  buildLiveSnapshot,
  defaultThresholds,
  applyPreset,
  PRESETS,
  type QuotaWindowMetrics,
  type ProviderQuota,
} from "../src/index.ts";

const HOUR = 3_600_000;
const DAY = 86_400_000;

test("makeWindow derives timeLeftPercent from reset window", () => {
  const now = 1_700_000_000_000;
  const w = makeWindow({
    label: "Session",
    shortWindow: "5h",
    windowMinutes: 300,
    leftPercent: 99,
    resetsAt: now + 4 * HOUR + 39 * 60_000,
    nowMs: now,
  });
  assert.equal(w.leftPercent, 99);
  assert.ok(Math.abs(w.timeLeftPercent - (279 / 300) * 100) < 1e-9);
  assert.equal(Math.round(w.timeLeftPercent), 93);
});

test("clamps percentages and handles missing reset", () => {
  const now = 1_700_000_000_000;
  const w = makeWindow({ label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 140, resetsAt: null, nowMs: now });
  assert.equal(w.leftPercent, 100);
  assert.equal(w.timeLeftPercent, 100);
  const neg = makeWindow({ label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: -3, resetsAt: null, nowMs: now });
  assert.equal(neg.leftPercent, 0);
});

test("workday schedule uses Mon-Fri only for weekly windows", () => {
  // Monday 2026-01-05 12:00 local; window ends next Monday 12:00 (7 days, 5 workdays).
  const start = new Date(2026, 0, 5, 12, 0, 0, 0).getTime();
  const end = start + 7 * DAY;
  const now = new Date(2026, 0, 7, 12, 0, 0, 0).getTime(); // Wednesday noon: 3 workdays left (Wed pm, Thu, Fri) of 5
  const w: QuotaWindowMetrics = {
    label: "Weekly",
    shortWindow: "7d",
    leftPercent: 80,
    timeLeftPercent: 100 - (now - start) / (7 * DAY) * 100,
    resetsAt: end,
    windowMinutes: 10080,
  };
  const calendar = effectiveTimeLeftPercent(w, now, "7 Calendar Days");
  assert.ok(Math.abs(calendar - (end - now) / (7 * DAY) * 100) < 1e-6);
  const workdays = effectiveTimeLeftPercent(w, now, "5 Workdays (Mon-Fri)");
  // 3 workdays remain of 5 workdays -> 60%
  assert.ok(Math.abs(workdays - 60) < 1e-6, `expected 60, got ${workdays}`);
  // Session windows ignore workday mode
  const session = makeWindow({ label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 50, resetsAt: now + HOUR, nowMs: now });
  assert.ok(Math.abs(effectiveTimeLeftPercent(session, now, "5 Workdays (Mon-Fri)") - 20) < 1e-9);
});

test("workday ticks count", () => {
  const now = 1_700_000_000_000;
  const weekly = makeWindow({ label: "Weekly", shortWindow: "7d", windowMinutes: 10080, leftPercent: 50, resetsAt: now + 3 * DAY, nowMs: now });
  assert.equal(workdayTickFractions(weekly, "7 Calendar Days").length, 6);
  assert.equal(workdayTickFractions(weekly, "5 Workdays (Mon-Fri)").length, 4);
  assert.deepEqual(workdayTickFractions(makeWindow({ label: "S", shortWindow: "5h", windowMinutes: 300, leftPercent: 50, resetsAt: now + HOUR, nowMs: now }), "7 Calendar Days"), []);
});

test("pace status, badges and signed delta", () => {
  const now = 1_700_000_000_000;
  // left 99 vs target ~93 -> +6 => good/under pace
  const good = { label: "S", shortWindow: "5h", leftPercent: 99, timeLeftPercent: 93, resetsAt: null, windowMinutes: 300 };
  assert.equal(paceDelta(good), 6);
  assert.equal(paceBadgeLong(good, now, "7 Calendar Days"), "6% under pace");
  assert.equal(paceBadgeShort(good, now, "7 Calendar Days"), "Under pace");
  assert.equal(signedPaceDeltaString(good, now, "7 Calendar Days"), "+6%");
  // hot
  const hot = { label: "W", shortWindow: "7d", leftPercent: 14, timeLeftPercent: 46, resetsAt: null, windowMinutes: 10080 };
  assert.equal(paceBadgeLong(hot, now, "7 Calendar Days"), "32% over pace");
  assert.equal(paceBadgeShort(hot, now, "7 Calendar Days"), "−32% hot");
  assert.equal(signedPaceDeltaString(hot, now, "7 Calendar Days"), "-32%");
  assert.equal(signedPaceDeltaString(hot, now, "7 Calendar Days", false), "+32%");
  // on pace within ±5
  const on = { label: "S", shortWindow: "5h", leftPercent: 50, timeLeftPercent: 46, resetsAt: null, windowMinutes: 300 };
  assert.equal(paceBadgeLong(on, now, "7 Calendar Days"), "On pace");
  assert.equal(signedPaceDeltaString(on, now, "7 Calendar Days"), "+4%");
  const exact = { ...on, timeLeftPercent: 50 };
  assert.equal(signedPaceDeltaString(exact, now, "7 Calendar Days"), "0%");
});

test("formatDuration mirrors Swift output", () => {
  assert.equal(formatDuration(4 * 3600 + 39 * 60 + 5), "4h 39m");
  assert.equal(formatDuration(2 * 86400 + 19 * 3600 + 12), "2d 19h");
  assert.equal(formatDuration(45), "1m");
  assert.equal(formatDuration(59), "1m");
  assert.equal(formatDuration(60), "1m");
  assert.equal(formatDuration(3600), "1h 0m");
});

test("countdown and reset formatting", () => {
  const now = new Date(2026, 0, 5, 10, 0, 0, 0).getTime();
  const soon = makeWindow({ label: "S", shortWindow: "5h", windowMinutes: 300, leftPercent: 50, resetsAt: now + 20_000, nowMs: now });
  assert.equal(countdownString(soon, now), "Resetting");
  const later = makeWindow({ label: "S", shortWindow: "5h", windowMinutes: 300, leftPercent: 50, resetsAt: now + 4 * HOUR + 39 * 60_000, nowMs: now });
  assert.equal(countdownString(later, now), "4h 39m");
  assert.equal(resetClockString(later, now, true), "14:39");
  assert.equal(resetClockString(later, now, false), "2:39pm");
  const settings = defaultSettings();
  assert.equal(formattedReset(later, now, settings), "4h 39m · 14:39");
  assert.equal(formattedReset(later, now, { ...settings, resetTimeStyle: "Countdown Only" }), "4h 39m");
  assert.equal(formattedReset(later, now, { ...settings, resetTimeStyle: "Clock Only" }), "14:39");
  // invalid reset
  const invalid = { ...later, resetsAt: null };
  assert.equal(countdownString(invalid, now), "--");
});

test("forecast summary scenarios", () => {
  const now = 1_700_000_000_000;
  const depleted: QuotaWindowMetrics = { label: "S", shortWindow: "5h", leftPercent: 0, timeLeftPercent: 50, resetsAt: now + HOUR, windowMinutes: 300 };
  assert.equal(forecastSummary(depleted, now, "7 Calendar Days", true), "Depleted");
  assert.equal(forecastSummary(depleted, now, "7 Calendar Days"), "Quota depleted · Resets in 1h 0m");
  const full: QuotaWindowMetrics = { label: "S", shortWindow: "5h", leftPercent: 99.8, timeLeftPercent: 80, resetsAt: null, windowMinutes: 300 };
  assert.equal(forecastSummary(full, now, "7 Calendar Days", false), "20% in reserve · Lasts until reset");
  assert.equal(forecastSummary(full, now, "7 Calendar Days", true), "Full · Lasts until reset");
  const deficit: QuotaWindowMetrics = { label: "W", shortWindow: "7d", leftPercent: 20, timeLeftPercent: 60, resetsAt: null, windowMinutes: 10080 };
  const summary = forecastSummary(deficit, now, "7 Calendar Days");
  assert.match(summary, /^40% in deficit · Runs out in (\d+d \d+h|\d+h \d+m)$/);
  const reserve: QuotaWindowMetrics = { label: "S", shortWindow: "5h", leftPercent: 80, timeLeftPercent: 50, resetsAt: null, windowMinutes: 300 };
  assert.equal(forecastSummary(reserve, now, "7 Calendar Days"), "30% in reserve · Lasts until reset · 2.5× headroom");
  const headroom: QuotaWindowMetrics = { ...reserve, resetsAt: now + 2 * HOUR, timeLeftPercent: 40 };
  assert.match(forecastSummary(headroom, now, "7 Calendar Days"), /^40% in reserve · Lasts until reset · 3\.0× headroom$/);
});

test("settings presets preserve provider enablement and custom colors", () => {
  const base = decodeSettings({
    disabledProviders: ["gemini", "bogus"],
    customAccentHex: { codex: "#112233", claude: "nope" },
    use24HourClock: false,
    paceSchedule: "5 Workdays (Mon–Fri)",
    colorTheme: "Monochrome",
    resetTimeStyle: "Clock Only",
  });
  assert.deepEqual(base.disabledProviders, ["gemini"]);
  assert.deepEqual(base.customAccentHex, { codex: "#112233" });
  assert.equal(base.colorTheme, "OpenAI Mono");
  assert.equal(base.paceSchedule, "5 Workdays (Mon-Fri)");
  assert.equal(base.resetTimeStyle, "Clock Only");
  const applied = applyPreset(base, PRESETS.detailed());
  assert.deepEqual(applied.disabledProviders, ["gemini"]);
  assert.deepEqual(applied.customAccentHex, { codex: "#112233" });
  assert.equal(applied.use24HourClock, false);
  assert.equal(applied.paceSchedule, "5 Workdays (Mon-Fri)");
  assert.equal(applied.showHeaderTitle, true);
  assert.equal(applied.windowLabelStyle, "Standard (Session)");
});

test("accounts guarantee primaries, sanitize and sort", () => {
  const accounts = loadAccounts([
    { id: "codex-work", provider: "codex", label: "Work" },
    { id: "codex-work", provider: "codex", label: "Dup" },
    { id: "claude", provider: "codex" },
    { id: "bad id!", provider: "claude", label: "  Extra\u0007  " },
  ]);
  assert.equal(accounts.filter((a) => a.id === "codex").length, 1);
  assert.equal(accounts.filter((a) => a.id === "codex-work").length, 1);
  assert.equal(accounts.length, 10); // 8 primaries + 2 extras
  assert.equal(accounts[0].id, "codex");
  assert.equal(accounts[1].id, "codex-work");
  assert.equal(accounts.find((a) => a.id === "claude")!.label, "Claude");
  const added = addAccount([defaultAccount("codex")], "codex", "Shared", "~/.codex-shared");
  assert.ok(added);
  assert.equal(added!.accounts.length, 2);
  assert.equal(removeAccount(added!.accounts, "codex").length, 2);
  assert.equal(removeAccount(added!.accounts, added!.account.id).length, 1);
  assert.deepEqual(sortAccounts(added!.accounts).map((a) => a.id)[0], "codex");
});

test("normalized snapshot round-trips and stays Swift-compatible", () => {
  const now = 1_700_000_000_000;
  const settings = { ...defaultSettings(), showColumnHeaders: true, colorTheme: "Classic" as const, disabledProviders: ["cursor"] };
  const snap = buildLiveSnapshot(
    [
      {
        provider: "codex",
        accountID: "codex",
        accountLabel: null,
        session: makeWindow({ label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 99, resetsAt: now + 4 * HOUR, nowMs: now }),
        weekly: makeWindow({ label: "Weekly", shortWindow: "7d", windowMinutes: 10080, leftPercent: 15, resetsAt: now + 4 * DAY, nowMs: now }),
        updatedAt: now,
      },
      {
        provider: "codex",
        accountID: "codex-work",
        accountLabel: "Work",
        session: makeWindow({ label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 50, resetsAt: now + 2 * HOUR, nowMs: now }),
        weekly: makeWindow({ label: "Weekly", shortWindow: "7d", windowMinutes: 10080, leftPercent: 40, resetsAt: now + 3 * DAY, nowMs: now }),
        updatedAt: now,
      },
    ],
    { nowMs: now, settings },
  );
  const dto = encodeNormalized(snap, now);
  assert.equal(dto.schemaVersion, 1);
  assert.equal(dto.providers.length, 2);
  assert.equal(dto.providers[1].accountLabel, "Work");
  assert.equal(dto.providers[0].accountLabel, null);
  assert.equal(dto.settings?.colorTheme, "Classic");
  // encodes resets as seconds since epoch
  assert.equal(dto.providers[0].session.resetsAtEpoch, (now + 4 * HOUR) / 1000);

  const parsed = decodeNormalized(JSON.stringify(dto), now);
  assert.ok(parsed);
  assert.equal(parsed.settings.colorTheme, "Classic");
  assert.equal(parsed.providers["codex-work"].accountLabel, "Work");
  assert.equal(parsed.providers["codex"].session.leftPercent, 99);
  assert.equal(parsed.providers["codex"].session.resetsAt, now + 4 * HOUR);
  // invalid inputs
  assert.equal(decodeNormalized("not json", now), null);
  assert.equal(decodeNormalized(JSON.stringify({ ...dto, schemaVersion: 2 }), now), null);
  assert.equal(decodeNormalized(JSON.stringify({ ...dto, generatedAtEpoch: -5 }), now), null);
  const badProvider = JSON.parse(JSON.stringify(dto));
  badProvider.providers[0].session.windowMinutes = 0;
  assert.equal(decodeNormalized(JSON.stringify(badProvider), now)?.providers.codex, undefined);
});

test("demo snapshots match Swift fixtures", () => {
  const now = 1_700_000_000_000;
  const balanced = demoSnapshot("Balanced", now);
  assert.equal(balanced.providers.codex.session.leftPercent, 99);
  assert.equal(balanced.providers.codex.weekly.leftPercent, 15);
  assert.equal(balanced.providers.claude.weekly.leftPercent, 1);
  assert.equal(balanced.providers.antigravity.session.leftPercent, 92);
  assert.equal(balanced.isLiveData, false);
  const heavy = demoSnapshot("Heavy Burn", now);
  assert.equal(heavy.providers.codex.session.leftPercent, 22);
  assert.equal(heavy.providers.claude.weekly.leftPercent, 3);
  const fresh = demoSnapshot("Fresh Reset", now);
  assert.equal(fresh.providers.codex.session.leftPercent, 100);
  assert.equal(fresh.providers.antigravity.weekly.leftPercent, 91);
});
