import { readFileSync } from "node:fs";
import { decodeNormalized, paceDelta, workdayTickFractions } from "../../core/src/index.ts";

const inPath = process.argv[2];
if (!inPath) throw new Error("usage: check-ts.ts <swift-snapshot-json>");
const parsed = decodeNormalized(readFileSync(inPath, "utf8"), Date.now());
if (!parsed) throw new Error("TS decode failed");
const codex = parsed.providers["codex"];
const team = parsed.providers["claude-team"];
if (!codex || !team) throw new Error("missing accounts");
if (codex.session.leftPercent !== 88 || codex.weekly.leftPercent !== 33) throw new Error("codex values");
if (team.accountLabel !== "Team" || team.session.leftPercent !== 61) throw new Error("team values");
if (parsed.settings.colorTheme !== "Provider Brand" || parsed.settings.use24HourClock !== false || parsed.settings.paceSchedule !== "5 Workdays (Mon-Fri)") {
  throw new Error("settings mismatch: " + JSON.stringify(parsed.settings));
}
if (parsed.settings.showHeaderTitle !== true || parsed.settings.showWarningMarkers !== true) throw new Error("detailed preset mismatch");
if (workdayTickFractions(codex.weekly, parsed.settings.paceSchedule).length !== 4) throw new Error("workday ticks");
console.log("TS_DECODE_OK", codex.session.leftPercent, team.accountLabel, parsed.settings.colorTheme, parsed.settings.paceSchedule, "delta=" + paceDelta(codex.session, Date.now(), parsed.settings.paceSchedule));
