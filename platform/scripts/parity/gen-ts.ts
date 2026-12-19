import { writeFileSync } from "node:fs";
import { buildLiveSnapshot, makeWindow, defaultSettings, encodeNormalized } from "../../core/src/index.ts";

const outPath = process.argv[2];
if (!outPath) throw new Error("usage: gen-ts.ts <out-path>");
const now = 1_700_000_000_000;
const settings = {
  ...defaultSettings(),
  showColumnHeaders: true,
  colorTheme: "Classic" as const,
  disabledProviders: ["cursor"],
  paceSchedule: "5 Workdays (Mon-Fri)" as const,
};
const quotas = [
  {
    provider: "codex" as const,
    accountID: "codex",
    accountLabel: null,
    session: makeWindow({ label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 99, resetsAt: now + 4 * 3_600_000, nowMs: now }),
    weekly: makeWindow({ label: "Weekly", shortWindow: "7d", windowMinutes: 10080, leftPercent: 15, resetsAt: now + 4 * 86_400_000 + 7 * 3_600_000, nowMs: now }),
    updatedAt: now,
  },
  {
    provider: "claude" as const,
    accountID: "claude-work",
    accountLabel: "Work",
    session: makeWindow({ label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 42, resetsAt: now + 2 * 3_600_000, nowMs: now }),
    weekly: makeWindow({ label: "Weekly", shortWindow: "7d", windowMinutes: 10080, leftPercent: 1, resetsAt: now + 2 * 86_400_000, nowMs: now }),
    updatedAt: now,
  },
];
const snap = buildLiveSnapshot(quotas, { nowMs: now, settings });
writeFileSync(outPath, JSON.stringify(encodeNormalized(snap, now)));
console.log("TS_ENCODE_OK", outPath);
