import {
  allAccounts,
  decodeSettings,
  defaultSettings,
  emptySnapshot,
  type PaceSnapshot,
  type PlanWindowLayout,
  type ProviderAccount,
  type ProviderQuota,
  type QuotaWindowMetrics,
  type WidgetDisplaySettings,
} from "./model.ts";
import { hasValidTiming, isValidEpoch, makeWindow } from "./pacing.ts";
import { isTrackedProvider, PROVIDERS, TRACKED_PROVIDERS, type TrackedProvider } from "./providers.ts";

export const SCHEMA_VERSION = 1;
export const MAX_SNAPSHOT_BYTES = 1_048_576;
export const MAX_SNAPSHOT_ACCOUNTS = 128;

export interface WindowDTO {
  leftPercent: number;
  resetsAtEpoch?: number | null;
  windowMinutes: number;
}

export interface ProviderDTO {
  provider: string;
  accountId?: string | null;
  accountLabel?: string | null;
  session: WindowDTO;
  weekly: WindowDTO;
  updatedAtEpoch?: number | null;
  planWindowLayout?: PlanWindowLayout | null;
}

export interface NormalizedSnapshotDTO {
  schemaVersion: number;
  generatedAtEpoch: number;
  settings?: WidgetDisplaySettings | null;
  providers: ProviderDTO[];
}

/** Encodes the zero-PII normalized snapshot JSON understood by the Apple apps and widgets. */
export function encodeNormalized(snapshot: PaceSnapshot, nowMs: number): NormalizedSnapshotDTO {
  if (!snapshot.isLiveData || Object.keys(snapshot.providers).length === 0) {
    throw new Error("No live quota data to export.");
  }
  const generatedAtEpoch = (snapshot.generatedAt ?? nowMs) / 1000;
  if (!isValidEpoch(generatedAtEpoch, nowMs)) throw new Error("Invalid snapshot timestamp.");

  const providers: ProviderDTO[] = [];
  for (const q of allAccounts(snapshot)) {
    const valid =
      hasValidTiming(q.session.windowMinutes, q.session.resetsAt, nowMs) &&
      hasValidTiming(q.weekly.windowMinutes, q.weekly.resetsAt, nowMs) &&
      (q.updatedAt == null || isValidEpoch(q.updatedAt / 1000, nowMs));
    if (!valid) continue;
    const dtoEntry: ProviderDTO = {
      provider: q.provider,
      accountId: q.accountID,
      accountLabel: q.accountID === q.provider ? null : q.accountLabel ?? "Account",
      session: {
        leftPercent: q.session.leftPercent,
        resetsAtEpoch: q.session.resetsAt != null ? q.session.resetsAt / 1000 : null,
        windowMinutes: q.session.windowMinutes,
      },
      weekly: {
        leftPercent: q.weekly.leftPercent,
        resetsAtEpoch: q.weekly.resetsAt != null ? q.weekly.resetsAt / 1000 : null,
        windowMinutes: q.weekly.windowMinutes,
      },
      updatedAtEpoch: q.updatedAt != null ? q.updatedAt / 1000 : null,
    };
    if (q.planWindowLayout && q.planWindowLayout !== "dual") {
      dtoEntry.planWindowLayout = q.planWindowLayout;
    }
    providers.push(dtoEntry);
  }
  if (providers.length === 0) throw new Error("No valid quota data to export.");
  return {
    schemaVersion: SCHEMA_VERSION,
    generatedAtEpoch,
    settings: snapshot.settings,
    providers,
  };
}

function formatShortWindow(minutes: number, fallback: string): string {
  if (!Number.isFinite(minutes) || minutes <= 0) return fallback;
  const rounded = Math.round(minutes);
  if (rounded % 1440 === 0) return `${rounded / 1440}d`;
  if (rounded % 60 === 0) return `${rounded / 60}h`;
  return `${rounded}m`;
}

function decodeWindow(dto: unknown, label: string, shortWindow: string, nowMs: number): QuotaWindowMetrics | null {
  if (!dto || typeof dto !== "object") return null;
  const raw = dto as Record<string, unknown>;
  if (typeof raw.leftPercent !== "number" || !Number.isFinite(raw.leftPercent)) return null;
  if (typeof raw.windowMinutes !== "number" || !Number.isInteger(raw.windowMinutes)) return null;
  let resetsMs: number | null = null;
  if (raw.resetsAtEpoch != null) {
    if (typeof raw.resetsAtEpoch !== "number" || !Number.isFinite(raw.resetsAtEpoch)) return null;
    if (!isValidEpoch(raw.resetsAtEpoch, nowMs)) return null;
    resetsMs = raw.resetsAtEpoch * 1000;
  }
  if (!hasValidTiming(raw.windowMinutes, resetsMs, nowMs)) return null;
  return makeWindow({
    label,
    shortWindow,
    windowMinutes: raw.windowMinutes,
    leftPercent: raw.leftPercent,
    resetsAt: resetsMs,
    nowMs,
  });
}

function sanitizeAccountLabel(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  const cleaned = raw.replace(/[\u0000-\u001f\u007f-\u009f]/g, "").trim();
  return cleaned ? cleaned.slice(0, 32) : null;
}

/** Decodes normalized AgentPace snapshot JSON. Returns null on malformed / unsafe input. */
export function decodeNormalized(input: string | Uint8Array, nowMs: number): PaceSnapshot | null {
  try {
    const text = typeof input === "string" ? input : new TextDecoder().decode(input);
    if (new TextEncoder().encode(text).byteLength > MAX_SNAPSHOT_BYTES) return null;
    const raw = JSON.parse(text) as Record<string, unknown>;
    if (!raw || typeof raw !== "object") return null;
    if (raw.schemaVersion !== SCHEMA_VERSION) return null;
    if (typeof raw.generatedAtEpoch !== "number" || !Number.isFinite(raw.generatedAtEpoch)) return null;
    if (!isValidEpoch(raw.generatedAtEpoch, nowMs)) return null;
    if (!Array.isArray(raw.providers) || raw.providers.length > MAX_SNAPSHOT_ACCOUNTS) return null;

    const generatedAt = raw.generatedAtEpoch * 1000;
    const map: Record<string, ProviderQuota> = {};
    for (const entry of raw.providers) {
      if (!entry || typeof entry !== "object") continue;
      const item = entry as Record<string, unknown>;
      if (!isTrackedProvider(item.provider)) continue;
      const provider = item.provider;
      const rawID = typeof item.accountId === "string" ? item.accountId.trim() : "";
      const accountID = rawID ? rawID.slice(0, 64) : provider;
      if (map[accountID]) continue;
      const updatedEpochRaw = item.updatedAtEpoch ?? raw.generatedAtEpoch;
      if (typeof updatedEpochRaw !== "number" || !Number.isFinite(updatedEpochRaw)) continue;
      if (!isValidEpoch(updatedEpochRaw, nowMs)) continue;
      const layoutRaw = item.planWindowLayout;
      const planWindowLayout: PlanWindowLayout | undefined =
        layoutRaw === "sessionOnly" || layoutRaw === "weeklyOnly" || layoutRaw === "dual" ? layoutRaw : undefined;
      const rawSessionMins =
        item.session && typeof item.session === "object" && typeof (item.session as Record<string, unknown>).windowMinutes === "number"
          ? ((item.session as Record<string, unknown>).windowMinutes as number)
          : 300;
      const sessionIsMonthly = planWindowLayout === "sessionOnly" && rawSessionMins >= 28 * 1440 && rawSessionMins <= 31 * 1440;
      const sessionLabel = sessionIsMonthly ? "Monthly" : "Session";
      const sessionShort = formatShortWindow(rawSessionMins, "5h");
      const rawWeeklyMins =
        item.weekly && typeof item.weekly === "object" && typeof (item.weekly as Record<string, unknown>).windowMinutes === "number"
          ? ((item.weekly as Record<string, unknown>).windowMinutes as number)
          : 10080;
      const weeklyShort = formatShortWindow(rawWeeklyMins, "7d");
      const session = decodeWindow(item.session, sessionLabel, sessionShort, nowMs);
      const weekly = decodeWindow(item.weekly, "Weekly", weeklyShort, nowMs);
      if (!session || !weekly) continue;
      const accountLabel = accountID !== provider ? sanitizeAccountLabel(item.accountLabel) : null;
      const decodedQuota: ProviderQuota = {
        provider,
        accountID,
        accountLabel,
        session,
        weekly,
        updatedAt: updatedEpochRaw * 1000,
      };
      if (planWindowLayout && planWindowLayout !== "dual") {
        decodedQuota.planWindowLayout = planWindowLayout;
      }
      map[accountID] = decodedQuota;
    }
    if (Object.keys(map).length === 0) return null;
    return {
      generatedAt,
      providers: map,
      isLiveData: true,
      settings: decodeSettings(raw.settings),
    };
  } catch {
    return null;
  }
}

export type DemoScenario = "Balanced" | "Heavy Burn" | "Fresh Reset";
export const DEMO_SCENARIOS: readonly DemoScenario[] = ["Balanced", "Heavy Burn", "Fresh Reset"];

function demoQuota(
  provider: TrackedProvider,
  nowMs: number,
  session: { left: number; timeLeft: number; resetInMin: number },
  weekly: { left: number; timeLeft: number; resetInMin: number },
): ProviderQuota {
  return {
    provider,
    accountID: provider,
    accountLabel: null,
    session: {
      label: "Session",
      shortWindow: "5h",
      leftPercent: session.left,
      timeLeftPercent: session.timeLeft,
      resetsAt: nowMs + session.resetInMin * 60_000,
      windowMinutes: 300,
    },
    weekly: {
      label: "Weekly",
      shortWindow: "7d",
      leftPercent: weekly.left,
      timeLeftPercent: weekly.timeLeft,
      resetsAt: nowMs + weekly.resetInMin * 60_000,
      windowMinutes: 10080,
    },
    updatedAt: nowMs,
  };
}

export function demoSnapshot(scenario: DemoScenario, nowMs: number, settings: WidgetDisplaySettings = defaultSettings()): PaceSnapshot {
  let providers: ProviderQuota[];
  switch (scenario) {
    case "Heavy Burn":
      providers = [
        demoQuota("codex", nowMs, { left: 22, timeLeft: 58, resetInMin: 174 }, { left: 8, timeLeft: 51, resetInMin: 3 * 1440 + 14 * 60 }),
        demoQuota("claude", nowMs, { left: 14, timeLeft: 46, resetInMin: 138 }, { left: 3, timeLeft: 38, resetInMin: 2 * 1440 + 15 * 60 }),
        demoQuota("antigravity", nowMs, { left: 44, timeLeft: 48, resetInMin: 144 }, { left: 61, timeLeft: 64, resetInMin: 4 * 1440 + 11 * 60 }),
      ];
      break;
    case "Fresh Reset":
      providers = [
        demoQuota("codex", nowMs, { left: 100, timeLeft: 98, resetInMin: 294 }, { left: 94, timeLeft: 86, resetInMin: 6 * 1440 + 60 }),
        demoQuota("claude", nowMs, { left: 97, timeLeft: 88, resetInMin: 264 }, { left: 88, timeLeft: 82, resetInMin: 5 * 1440 + 18 * 60 }),
        demoQuota("antigravity", nowMs, { left: 96, timeLeft: 94, resetInMin: 282 }, { left: 91, timeLeft: 90, resetInMin: 6 * 1440 + 7 * 60 }),
      ];
      break;
    case "Balanced":
    default:
      providers = [
        demoQuota("codex", nowMs, { left: 99, timeLeft: 93, resetInMin: 279 }, { left: 15, timeLeft: 61, resetInMin: 4 * 1440 + 7 * 60 }),
        demoQuota("claude", nowMs, { left: 99, timeLeft: 89, resetInMin: 266 }, { left: 1, timeLeft: 40, resetInMin: 2 * 1440 + 19 * 60 }),
        demoQuota("antigravity", nowMs, { left: 92, timeLeft: 90, resetInMin: 269 }, { left: 86, timeLeft: 83, resetInMin: 5 * 1440 + 20 * 60 }),
      ];
  }
  const map: Record<string, ProviderQuota> = {};
  for (const q of providers) map[q.accountID] = q;
  return { generatedAt: nowMs, providers: map, isLiveData: false, settings: { ...settings } };
}

export function snapshotWithSettings(snapshot: PaceSnapshot, settings: WidgetDisplaySettings): PaceSnapshot {
  return { ...snapshot, settings };
}

export function projectSnapshot(snapshot: PaceSnapshot, dateMs: number): PaceSnapshot {
  const providers: Record<string, ProviderQuota> = {};
  for (const [key, q] of Object.entries(snapshot.providers)) {
    providers[key] = {
      ...q,
      session: projectWindowForSnapshot(q.session, dateMs),
      weekly: projectWindowForSnapshot(q.weekly, dateMs),
    };
  }
  return { ...snapshot, providers };
}

function projectWindowForSnapshot(window: QuotaWindowMetrics, dateMs: number): QuotaWindowMetrics {
  if (window.resetsAt == null) return window;
  const totalSeconds = Math.max(1, window.windowMinutes) * 60;
  const remainingSec = Math.max(0, (window.resetsAt - dateMs) / 1000);
  return { ...window, timeLeftPercent: Math.max(0, Math.min(100, (remainingSec / totalSeconds) * 100)) };
}

export function buildLiveSnapshot(
  quotas: ProviderQuota[],
  options: { nowMs: number; settings: WidgetDisplaySettings; generatedAt?: number },
): PaceSnapshot {
  const providers: Record<string, ProviderQuota> = {};
  for (const q of quotas) providers[q.accountID] = q;
  return {
    generatedAt: options.generatedAt ?? options.nowMs,
    providers,
    isLiveData: Object.keys(providers).length > 0,
    settings: options.settings,
  };
}

export { emptySnapshot };

export interface AccountProfile {
  account: ProviderAccount;
  provider: TrackedProvider;
  displayName: string;
}

export function profileFor(account: ProviderAccount): AccountProfile {
  return {
    account,
    provider: account.provider,
    displayName: account.id === account.provider ? PROVIDERS[account.provider].displayName : account.label || "Account",
  };
}

export function allProviderIDs(): readonly TrackedProvider[] {
  return TRACKED_PROVIDERS;
}
