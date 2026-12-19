import type {
  PaceScheduleMode,
  PaceStatus,
  ProviderQuota,
  QuotaWindowMetrics,
  WidgetDisplaySettings,
} from "./model.ts";

const MAX_WINDOW_MINUTES = 366 * 24 * 60;
const DAY_MS = 86_400_000;

export function isValidEpoch(epochSeconds: number, nowMs: number): boolean {
  if (!Number.isFinite(epochSeconds) || epochSeconds <= 0) return false;
  const latest = Math.min(2_147_483_647, nowMs / 1000 + 5 * 366 * 86_400);
  return epochSeconds <= latest;
}

export function hasValidTiming(windowMinutes: number, resetMs: number | null | undefined, nowMs: number): boolean {
  if (!Number.isInteger(windowMinutes) || windowMinutes < 1 || windowMinutes > MAX_WINDOW_MINUTES) return false;
  if (resetMs == null) return true;
  return isValidEpoch(resetMs / 1000, nowMs);
}

function clampPercent(value: number): number {
  return Number.isFinite(value) ? Math.max(0, Math.min(100, value)) : 0;
}

export function makeWindow(args: {
  label: string;
  shortWindow: string;
  windowMinutes: number;
  leftPercent: number;
  resetsAt?: number | null;
  nowMs: number;
}): QuotaWindowMetrics {
  const left = clampPercent(args.leftPercent);
  const totalSeconds = Math.max(1, args.windowMinutes) * 60;
  const timeLeft =
    args.resetsAt != null
      ? Math.max(0, Math.min(100, (Math.max(0, (args.resetsAt - args.nowMs) / 1000) / totalSeconds) * 100))
      : left;
  return {
    label: args.label,
    shortWindow: args.shortWindow,
    leftPercent: left,
    timeLeftPercent: timeLeft,
    resetsAt: args.resetsAt ?? null,
    windowMinutes: args.windowMinutes,
  };
}

export function projectedWindow(window: QuotaWindowMetrics, dateMs: number): QuotaWindowMetrics {
  if (window.resetsAt == null) return window;
  const totalSeconds = Math.max(1, window.windowMinutes) * 60;
  const remainingSec = Math.max(0, (window.resetsAt - dateMs) / 1000);
  const projectedTimeLeft = Math.max(0, Math.min(100, (remainingSec / totalSeconds) * 100));
  return { ...window, timeLeftPercent: projectedTimeLeft };
}

export function projectedQuota(quota: ProviderQuota, dateMs: number): ProviderQuota {
  return {
    ...quota,
    session: projectedWindow(quota.session, dateMs),
    weekly: projectedWindow(quota.weekly, dateMs),
  };
}

export function roundedLeft(window: QuotaWindowMetrics): number {
  return Math.round(window.leftPercent);
}

export function displayedPercent(window: QuotaWindowMetrics, showUsed: boolean): number {
  return showUsed ? Math.max(0, Math.min(100, 100 - window.leftPercent)) : window.leftPercent;
}

export function displayedTargetPercent(
  window: QuotaWindowMetrics,
  showUsed: boolean,
  schedule: PaceScheduleMode,
  nowMs: number,
): number {
  const targetLeft = effectiveTimeLeftPercent(window, nowMs, schedule);
  return showUsed ? Math.max(0, Math.min(100, 100 - targetLeft)) : targetLeft;
}

export function displayedRoundedPercent(window: QuotaWindowMetrics, showUsed: boolean): number {
  return Math.round(displayedPercent(window, showUsed));
}

export function isWeeklyWindow(window: QuotaWindowMetrics): boolean {
  return window.windowMinutes >= 7200;
}

function workdaySeconds(startMs: number, endMs: number): number {
  if (endMs <= startMs) return 0;
  let cursor = startMs;
  let total = 0;
  let safety = 0;
  while (cursor < endMs && safety < 40) {
    safety += 1;
    const d = new Date(cursor);
    const nextMidnight = new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1, 0, 0, 0, 0).getTime();
    const segEnd = Math.min(nextMidnight, endMs);
    const weekday = d.getDay();
    if (weekday !== 0 && weekday !== 6) total += (segEnd - cursor) / 1000;
    cursor = segEnd;
  }
  return total;
}

export function effectiveTimeLeftPercent(
  window: QuotaWindowMetrics,
  nowMs: number,
  schedule: PaceScheduleMode = "7 Calendar Days",
): number {
  if (window.resetsAt == null || !hasValidTiming(window.windowMinutes, window.resetsAt, nowMs)) {
    return window.timeLeftPercent;
  }
  const totalSeconds = Math.max(1, window.windowMinutes) * 60;
  if (schedule === "5 Workdays (Mon-Fri)" && isWeeklyWindow(window)) {
    const windowStart = window.resetsAt - totalSeconds * 1000;
    const totalWork = workdaySeconds(windowStart, window.resetsAt);
    if (totalWork <= 60) return window.timeLeftPercent;
    const remWork = workdaySeconds(nowMs, window.resetsAt);
    return Math.max(0, Math.min(100, (remWork / totalWork) * 100));
  }
  const remainingSec = Math.max(0, (window.resetsAt - nowMs) / 1000);
  return Math.max(0, Math.min(100, (remainingSec / totalSeconds) * 100));
}

export function workdayTickFractions(window: QuotaWindowMetrics, schedule: PaceScheduleMode): number[] {
  if (!isWeeklyWindow(window)) return [];
  const count = schedule === "5 Workdays (Mon-Fri)" ? 5 : 7;
  const out: number[] = [];
  for (let i = 1; i < count; i += 1) out.push(i / count);
  return out;
}

export function paceDelta(window: QuotaWindowMetrics, at?: number | null, schedule: PaceScheduleMode = "7 Calendar Days"): number {
  if (at == null) return Math.round(window.leftPercent - window.timeLeftPercent);
  return Math.round(window.leftPercent - effectiveTimeLeftPercent(window, at, schedule));
}

export function statusForDelta(delta: number): PaceStatus {
  if (delta < -5) return "hot";
  if (delta > 5) return "good";
  return "pace";
}

export function windowStatus(window: QuotaWindowMetrics, at: number, schedule: PaceScheduleMode): PaceStatus {
  return statusForDelta(paceDelta(window, at, schedule));
}

export function paceBadgeLong(window: QuotaWindowMetrics, at: number, schedule: PaceScheduleMode): string {
  const d = paceDelta(window, at, schedule);
  if (d < -5) return `${Math.abs(d)}% over pace`;
  if (d > 5) return `${d}% under pace`;
  return "On pace";
}

export function paceBadgeShort(window: QuotaWindowMetrics, at: number, schedule: PaceScheduleMode): string {
  const d = paceDelta(window, at, schedule);
  if (d < -5) return `−${Math.abs(d)}% hot`;
  if (d > 5) return "Under pace";
  return "On pace";
}

export function signedPaceDeltaString(
  window: QuotaWindowMetrics,
  at: number,
  schedule: PaceScheduleMode,
  reserveIsPositive = true,
): string {
  const d = paceDelta(window, at, schedule);
  const signed = reserveIsPositive ? d : -d;
  if (signed > 0) return `+${signed}%`;
  if (signed < 0) return `${signed}%`;
  return "0%";
}

export function formatDuration(seconds: number): string {
  if (!Number.isFinite(seconds)) return "--";
  const totalMinutes = Math.floor(Math.max(60, seconds) / 60);
  if (!Number.isFinite(totalMinutes)) return "--";
  const days = Math.floor(totalMinutes / 1440);
  const hours = Math.floor((totalMinutes % 1440) / 60);
  const mins = totalMinutes % 60;
  if (days > 0) return `${days}d ${hours}h`;
  if (hours > 0) return `${hours}h ${mins}m`;
  return `${Math.max(1, mins)}m`;
}

export function countdownString(window: QuotaWindowMetrics, nowMs: number): string {
  if (window.resetsAt == null || !isValidEpoch(window.resetsAt / 1000, nowMs)) return "--";
  const seconds = (window.resetsAt - nowMs) / 1000;
  if (!Number.isFinite(seconds)) return "--";
  if (seconds <= 30) return "Resetting";
  return formatDuration(seconds);
}

export function forecastSummary(
  window: QuotaWindowMetrics,
  nowMs: number,
  schedule: PaceScheduleMode = "7 Calendar Days",
  compact = false,
): string {
  const targetLeft = effectiveTimeLeftPercent(window, nowMs, schedule);
  const d = Math.round(window.leftPercent - targetLeft);
  const usedPct = Math.max(0, 100 - window.leftPercent);
  const elapsedPct = Math.max(0, 100 - targetLeft);

  if (window.leftPercent <= 0.5) {
    return compact ? "Depleted" : `Quota depleted · Resets in ${countdownString(window, nowMs)}`;
  }
  if (usedPct < 0.5) {
    return compact ? "Full · Lasts until reset" : `${Math.max(0, d)}% in reserve · Lasts until reset`;
  }

  const totalSeconds = Math.max(1, window.windowMinutes) * 60;
  const remainingSeconds =
    window.resetsAt != null ? Math.max(0, (window.resetsAt - nowMs) / 1000) : totalSeconds * (window.timeLeftPercent / 100);

  const burnRatio = elapsedPct > 1.5 ? usedPct / elapsedPct : 1.0;
  if (d < -3 && burnRatio > 1.02) {
    const elapsedSeconds = Math.max(60, totalSeconds - remainingSeconds);
    const pctPerSecond = usedPct / elapsedSeconds;
    const secsUntilEmpty = pctPerSecond > 0 ? window.leftPercent / pctPerSecond : remainingSeconds;
    const runsOutStr = formatDuration(secsUntilEmpty);
    if (compact) return `${Math.abs(d)}% deficit · Runs out in ${runsOutStr}`;
    return `${Math.abs(d)}% in deficit · Runs out in ${runsOutStr}`;
  }
  if (d > 3) {
    const headroom = burnRatio > 0.05 ? Math.min(9.9, 1.0 / burnRatio) : 9.9;
    const headStr = headroom >= 1.15 && headroom < 9.5 ? ` · ${headroom.toFixed(1)}× headroom` : "";
    if (compact) return `${d}% reserve · Lasts until reset`;
    return `${d}% in reserve · Lasts until reset${headStr}`;
  }
  return "On pace · Lasts until reset";
}

export function willRunOutBeforeReset(window: QuotaWindowMetrics, nowMs: number, schedule: PaceScheduleMode): boolean {
  return paceDelta(window, nowMs, schedule) < -10 && window.leftPercent < 60;
}

const WEEKDAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

function pad2(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

export function formatTimeOnly(dateMs: number, use24Hour: boolean): string {
  const d = new Date(dateMs);
  if (use24Hour) return `${pad2(d.getHours())}:${pad2(d.getMinutes())}`;
  const hour12 = d.getHours() % 12 || 12;
  const suffix = d.getHours() >= 12 ? "pm" : "am";
  return `${hour12}:${pad2(d.getMinutes())}${suffix}`;
}

export function formatDayAndTime(dateMs: number, use24Hour: boolean): string {
  const d = new Date(dateMs);
  return `${WEEKDAYS[d.getDay()]} ${formatTimeOnly(dateMs, use24Hour)}`;
}

export function formatDayOnly(dateMs: number): string {
  return WEEKDAYS[new Date(dateMs).getDay()];
}

export function formatMonthDayAndTime(dateMs: number, use24Hour: boolean): string {
  const d = new Date(dateMs);
  return `${MONTHS[d.getMonth()]} ${d.getDate()} ${formatTimeOnly(dateMs, use24Hour)}`;
}

export function formatMonthDayOnly(dateMs: number): string {
  const d = new Date(dateMs);
  return `${MONTHS[d.getMonth()]} ${d.getDate()}`;
}

export function formatClockSeconds(dateMs: number): string {
  const d = new Date(dateMs);
  return `${pad2(d.getHours())}:${pad2(d.getMinutes())}:${pad2(d.getSeconds())}`;
}

function sameLocalDay(a: number, b: number): boolean {
  const da = new Date(a);
  const db = new Date(b);
  return (
    da.getFullYear() === db.getFullYear() &&
    da.getMonth() === db.getMonth() &&
    da.getDate() === db.getDate()
  );
}

export function resetClockString(window: QuotaWindowMetrics, nowMs: number, use24Hour = true): string {
  if (window.resetsAt == null || !isValidEpoch(window.resetsAt / 1000, nowMs)) return "--";
  const deltaSec = (window.resetsAt - nowMs) / 1000;
  if (sameLocalDay(window.resetsAt, nowMs) || deltaSec < 20 * 3600) {
    return formatTimeOnly(window.resetsAt, use24Hour);
  }
  if (deltaSec < 6 * 86_400) return formatDayAndTime(window.resetsAt, use24Hour);
  return formatMonthDayAndTime(window.resetsAt, use24Hour);
}

export function resetShortDayOrTime(window: QuotaWindowMetrics, nowMs: number, use24Hour = true): string {
  if (window.resetsAt == null || !isValidEpoch(window.resetsAt / 1000, nowMs)) return "--";
  const deltaSec = (window.resetsAt - nowMs) / 1000;
  if (sameLocalDay(window.resetsAt, nowMs) || deltaSec < 20 * 3600) {
    return formatTimeOnly(window.resetsAt, use24Hour);
  }
  if (deltaSec < 6 * 86_400) return formatDayOnly(window.resetsAt);
  return formatMonthDayOnly(window.resetsAt);
}

export function formattedReset(window: QuotaWindowMetrics, nowMs: number, settings: WidgetDisplaySettings): string {
  switch (settings.resetTimeStyle) {
    case "Countdown Only":
      return countdownString(window, nowMs);
    case "Clock Only":
      return resetClockString(window, nowMs, settings.use24HourClock);
    case "Countdown + Clock":
    default:
      return `${countdownString(window, nowMs)} · ${resetClockString(window, nowMs, settings.use24HourClock)}`;
  }
}

/** Parses ISO-8601 timestamps including fractional seconds; returns epoch ms or null. */
export function parseISO8601(value: string | null | undefined): number | null {
  if (typeof value !== "string" || value.length === 0 || value.length > 64) return null;
  // Date.parse handles RFC3339 with offsets/fractions in modern JS engines.
  const ms = Date.parse(value);
  return Number.isFinite(ms) ? ms : null;
}

export { DAY_MS };
