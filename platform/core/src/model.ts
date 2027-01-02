import { isTrackedProvider, providerOrder, PROVIDERS, TRACKED_PROVIDERS } from "./providers.ts";
import type { TrackedProvider } from "./providers.ts";

export type { TrackedProvider };

export type PaceStatus = "good" | "pace" | "hot";

export type ResetTimeStyle = "Countdown + Clock" | "Countdown Only" | "Clock Only";

export type PaceColorTheme = "Raycast" | "OpenAI Mono" | "Provider Brand" | "Classic";

export type PaceScheduleMode = "7 Calendar Days" | "5 Workdays (Mon-Fri)";

export type WindowLabelStyle =
  | "Icon + 5h/7d"
  | "Pure Icons"
  | "5H / 7D"
  | "Whisper (session)"
  | "Standard (Session)"
  | "Hidden";

export const RESET_TIME_STYLES: readonly ResetTimeStyle[] = ["Countdown + Clock", "Countdown Only", "Clock Only"];
export const PACE_COLOR_THEMES: readonly PaceColorTheme[] = ["Raycast", "OpenAI Mono", "Provider Brand", "Classic"];
export const PACE_SCHEDULE_MODES: readonly PaceScheduleMode[] = ["7 Calendar Days", "5 Workdays (Mon-Fri)"];
export const WINDOW_LABEL_STYLES: readonly WindowLabelStyle[] = [
  "Icon + 5h/7d",
  "Pure Icons",
  "5H / 7D",
  "Whisper (session)",
  "Standard (Session)",
  "Hidden",
];

export interface ProviderAccount {
  id: string;
  provider: TrackedProvider;
  label: string;
  configDirectory?: string;
  customDropInPath?: string;
}

export interface QuotaWarningThresholds {
  sessionWarning: number;
  sessionCritical: number;
  weeklyWarning: number;
  weeklyCritical: number;
}

export type ProviderWarningOverrideMode = "Global" | "Custom" | "Off";

export interface ProviderWarningOverride {
  mode: ProviderWarningOverrideMode;
  thresholds: QuotaWarningThresholds;
}

export interface WidgetDisplaySettings {
  showHeaderTitle: boolean;
  showHeaderSubtitle: boolean;
  showColumnHeaders: boolean;
  showWindowDurations: boolean;
  showProviderNames: boolean;
  showPercentageText: boolean;
  showResetTime: boolean;
  showPaceLabels: boolean;
  showForecastText: boolean;
  showProviderIcons: boolean;
  showPaceTick: boolean;
  showDeficitHatch: boolean;
  showWorkdayTicks: boolean;
  showWarningMarkers: boolean;
  useSculptedIconNotch: boolean;
  showUsedPercent: boolean;
  resetTimeStyle: ResetTimeStyle;
  use24HourClock: boolean;
  colorTheme: PaceColorTheme;
  paceSchedule: PaceScheduleMode;
  windowLabelStyle: WindowLabelStyle;
  disabledProviders: string[];
  customAccentHex: Record<string, string>;
  warningThresholds: QuotaWarningThresholds;
  providerWarningOverrides: Record<string, ProviderWarningOverride>;
}

export interface QuotaWindowMetrics {
  label: string;
  shortWindow: string;
  leftPercent: number;
  timeLeftPercent: number;
  resetsAt: number | null;
  windowMinutes: number;
}

export type PlanWindowLayout = "dual" | "sessionOnly" | "weeklyOnly";

export interface ProviderQuota {
  provider: TrackedProvider;
  accountID: string;
  accountLabel?: string | null;
  session: QuotaWindowMetrics;
  weekly: QuotaWindowMetrics;
  updatedAt: number | null;
  planWindowLayout?: PlanWindowLayout;
}

export interface PaceSnapshot {
  generatedAt: number | null;
  providers: Record<string, ProviderQuota>;
  isLiveData: boolean;
  settings: WidgetDisplaySettings;
}

export function defaultThresholds(): QuotaWarningThresholds {
  return { sessionWarning: 50, sessionCritical: 20, weeklyWarning: 25, weeklyCritical: 10 };
}

function clampThreshold(value: unknown, fallback: number): number {
  const n = typeof value === "number" && Number.isFinite(value) ? Math.round(value) : fallback;
  return Math.max(1, Math.min(99, n));
}

export function normalizeThresholds(input: unknown): QuotaWarningThresholds {
  const raw = (input && typeof input === "object" ? input : {}) as Partial<QuotaWarningThresholds>;
  const d = defaultThresholds();
  return {
    sessionWarning: clampThreshold(raw.sessionWarning, d.sessionWarning),
    sessionCritical: clampThreshold(raw.sessionCritical, d.sessionCritical),
    weeklyWarning: clampThreshold(raw.weeklyWarning, d.weeklyWarning),
    weeklyCritical: clampThreshold(raw.weeklyCritical, d.weeklyCritical),
  };
}

export function defaultSettings(): WidgetDisplaySettings {
  return {
    showHeaderTitle: false,
    showHeaderSubtitle: false,
    showColumnHeaders: false,
    showWindowDurations: false,
    showProviderNames: false,
    showPercentageText: true,
    showResetTime: true,
    showPaceLabels: false,
    showForecastText: false,
    showProviderIcons: true,
    showPaceTick: true,
    showDeficitHatch: false,
    showWorkdayTicks: false,
    showWarningMarkers: false,
    useSculptedIconNotch: false,
    showUsedPercent: false,
    resetTimeStyle: "Countdown + Clock",
    use24HourClock: true,
    colorTheme: "Raycast",
    paceSchedule: "7 Calendar Days",
    windowLabelStyle: "5H / 7D",
    disabledProviders: [],
    customAccentHex: {},
    warningThresholds: defaultThresholds(),
    providerWarningOverrides: {},
  };
}

function isHexColor(value: unknown): value is string {
  return typeof value === "string" && /^#?[0-9a-fA-F]{6}$/.test(value.trim());
}

/** Decodes Swift-encoded WidgetDisplaySettings (or partial JS settings) with the same validation rules. */
export function decodeSettings(input: unknown): WidgetDisplaySettings {
  const d = defaultSettings();
  if (!input || typeof input !== "object") return d;
  const raw = input as Record<string, unknown>;
  const bool = (key: keyof WidgetDisplaySettings, fallback: boolean): boolean =>
    typeof raw[key] === "boolean" ? (raw[key] as boolean) : fallback;

  const settings: WidgetDisplaySettings = {
    showHeaderTitle: bool("showHeaderTitle", d.showHeaderTitle),
    showHeaderSubtitle: bool("showHeaderSubtitle", d.showHeaderSubtitle),
    showColumnHeaders: bool("showColumnHeaders", d.showColumnHeaders),
    showWindowDurations: bool("showWindowDurations", d.showWindowDurations),
    showProviderNames: bool("showProviderNames", d.showProviderNames),
    showPercentageText: bool("showPercentageText", d.showPercentageText),
    showResetTime: bool("showResetTime", d.showResetTime),
    showPaceLabels: bool("showPaceLabels", d.showPaceLabels),
    showForecastText: bool("showForecastText", d.showForecastText),
    showProviderIcons: bool("showProviderIcons", d.showProviderIcons),
    showPaceTick: bool("showPaceTick", d.showPaceTick),
    showDeficitHatch: bool("showDeficitHatch", d.showDeficitHatch),
    showWorkdayTicks: bool("showWorkdayTicks", d.showWorkdayTicks),
    showWarningMarkers: bool("showWarningMarkers", d.showWarningMarkers),
    useSculptedIconNotch: bool("useSculptedIconNotch", d.useSculptedIconNotch),
    showUsedPercent: bool("showUsedPercent", d.showUsedPercent),
    resetTimeStyle: RESET_TIME_STYLES.includes(raw.resetTimeStyle as ResetTimeStyle)
      ? (raw.resetTimeStyle as ResetTimeStyle)
      : d.resetTimeStyle,
    use24HourClock: bool("use24HourClock", d.use24HourClock),
    colorTheme: normalizeTheme(raw.colorTheme),
    paceSchedule: normalizeSchedule(raw.paceSchedule),
    windowLabelStyle: WINDOW_LABEL_STYLES.includes(raw.windowLabelStyle as WindowLabelStyle)
      ? (raw.windowLabelStyle as WindowLabelStyle)
      : d.windowLabelStyle,
    disabledProviders: [],
    customAccentHex: {},
    warningThresholds: normalizeThresholds(raw.warningThresholds),
    providerWarningOverrides: {},
  };

  const rawDisabled = Array.isArray(raw.disabledProviders) ? raw.disabledProviders : [];
  settings.disabledProviders = Array.from(
    new Set(rawDisabled.filter((v): v is string => typeof v === "string" && isTrackedProvider(v))),
  ).sort();

  if (raw.customAccentHex && typeof raw.customAccentHex === "object") {
    for (const [key, value] of Object.entries(raw.customAccentHex as Record<string, unknown>)) {
      if (isTrackedProvider(key) && isHexColor(value) && value.length <= 16) {
        settings.customAccentHex[key] = value;
      }
    }
  }

  if (raw.providerWarningOverrides && typeof raw.providerWarningOverrides === "object") {
    for (const [key, value] of Object.entries(raw.providerWarningOverrides as Record<string, unknown>)) {
      if (!isTrackedProvider(key) || !value || typeof value !== "object") continue;
      const ov = value as Record<string, unknown>;
      const mode: ProviderWarningOverrideMode =
        ov.mode === "Custom" || ov.mode === "Off" || ov.mode === "Global" ? ov.mode : "Global";
      settings.providerWarningOverrides[key] = { mode, thresholds: normalizeThresholds(ov.thresholds) };
    }
  }
  return settings;
}

function normalizeTheme(value: unknown): PaceColorTheme {
  switch (value) {
    case "OpenAI Mono":
    case "Monochrome":
    case "monochrome":
      return "OpenAI Mono";
    case "Provider Brand":
    case "brand":
      return "Provider Brand";
    case "Classic":
    case "Traffic Light":
    case "semantic":
      return "Classic";
    case "Raycast":
    case "surgical":
    default:
      return "Raycast";
  }
}

function normalizeSchedule(value: unknown): PaceScheduleMode {
  if (value === "5 Workdays (Mon-Fri)" || value === "5 Workdays (Mon–Fri)") return "5 Workdays (Mon-Fri)";
  return "7 Calendar Days";
}

export function isProviderEnabled(settings: WidgetDisplaySettings, provider: TrackedProvider): boolean {
  return !settings.disabledProviders.includes(provider);
}

export function setProviderEnabled(settings: WidgetDisplaySettings, provider: TrackedProvider, enabled: boolean): WidgetDisplaySettings {
  const disabled = settings.disabledProviders.filter((id) => id !== provider);
  if (!enabled) disabled.push(provider);
  return { ...settings, disabledProviders: disabled };
}

export function effectiveThresholds(
  settings: WidgetDisplaySettings,
  provider: TrackedProvider,
): QuotaWarningThresholds | null {
  const ov = settings.providerWarningOverrides[provider];
  if (!ov) return settings.warningThresholds;
  if (ov.mode === "Off") return null;
  if (ov.mode === "Custom") return ov.thresholds;
  return settings.warningThresholds;
}

export const PRESETS = {
  raycast: () => defaultSettings(),
  openAIMono: (): WidgetDisplaySettings => ({ ...defaultSettings(), showColumnHeaders: true, colorTheme: "OpenAI Mono" }),
  minimal: (): WidgetDisplaySettings => ({
    ...defaultSettings(),
    showHeaderTitle: true,
    showColumnHeaders: true,
    showProviderNames: true,
  }),
  detailed: (): WidgetDisplaySettings => ({
    ...defaultSettings(),
    showHeaderTitle: true,
    showHeaderSubtitle: true,
    showColumnHeaders: true,
    showWindowDurations: true,
    showProviderNames: true,
    showPaceLabels: true,
    showForecastText: true,
    showDeficitHatch: true,
    showWorkdayTicks: true,
    showWarningMarkers: true,
    windowLabelStyle: "Standard (Session)",
  }),
} as const;

export function applyPreset(current: WidgetDisplaySettings, preset: WidgetDisplaySettings): WidgetDisplaySettings {
  return {
    ...preset,
    disabledProviders: [...current.disabledProviders],
    customAccentHex: { ...current.customAccentHex },
    warningThresholds: { ...current.warningThresholds },
    providerWarningOverrides: { ...current.providerWarningOverrides },
    use24HourClock: current.use24HourClock,
    paceSchedule: current.paceSchedule,
  };
}

// MARK: - Accounts

function sanitizeLabel(raw: string | undefined | null): string {
  const cleaned = String(raw ?? "").replace(/[\u0000-\u001f\u007f-\u009f]/g, "").trim();
  return cleaned.slice(0, 32);
}

function sanitizeOptional(raw: string | undefined | null): string | undefined {
  if (raw == null) return undefined;
  const cleaned = String(raw).replace(/[\u0000-\u001f\u007f-\u009f]/g, "").trim();
  return cleaned ? cleaned.slice(0, 512) : undefined;
}

function makeID(provider: TrackedProvider): string {
  const rand = Math.random().toString(16).slice(2, 10).padEnd(8, "0");
  return `${provider}-${rand}`;
}

export function defaultAccount(provider: TrackedProvider): ProviderAccount {
  return { id: provider, provider, label: PROVIDERS[provider].displayName };
}

export function normalizeAccount(
  input: { id?: string; provider: TrackedProvider; label?: string; configDirectory?: string; customDropInPath?: string },
): ProviderAccount {
  const provider = input.provider;
  const rawID = (input.id ?? "").trim();
  const validID = rawID.length > 0 && rawID.length <= 64 && /^[0-9A-Za-z_-]+$/.test(rawID);
  const id = validID ? rawID : makeID(provider);
  const isDefault = id === provider;
  const trimmed = sanitizeLabel(input.label);
  const label = trimmed || (isDefault ? PROVIDERS[provider].displayName : "");
  const account: ProviderAccount = { id, provider, label };
  const config = sanitizeOptional(input.configDirectory);
  const dropIn = sanitizeOptional(input.customDropInPath);
  if (config) account.configDirectory = config;
  if (dropIn) account.customDropInPath = dropIn;
  return account;
}

export function isDefaultAccount(account: ProviderAccount): boolean {
  return account.id === account.provider;
}

export function accountDisplayName(account: ProviderAccount): string {
  if (isDefaultAccount(account)) return PROVIDERS[account.provider].displayName;
  return account.label || `${PROVIDERS[account.provider].displayName} Account`;
}

export function accountDisplayTitle(account: ProviderAccount): string {
  if (isDefaultAccount(account)) return PROVIDERS[account.provider].displayName;
  return `${PROVIDERS[account.provider].displayName} · ${accountDisplayName(account)}`;
}

export function dropInPath(account: ProviderAccount): string {
  if (account.customDropInPath) return account.customDropInPath;
  if (isDefaultAccount(account)) return `~/.config/agentpace/providers/${account.provider}.json`;
  return `~/.config/agentpace/providers/${account.provider}/${account.id}.json`;
}

export const MAX_ACCOUNTS_PER_PROVIDER = 8;

export function sortAccounts(accounts: ProviderAccount[]): ProviderAccount[] {
  return [...accounts].sort((lhs, rhs) => {
    const lp = providerOrder(lhs.provider);
    const rp = providerOrder(rhs.provider);
    if (lp !== rp) return lp - rp;
    const ld = isDefaultAccount(lhs);
    const rd = isDefaultAccount(rhs);
    if (ld !== rd) return ld ? -1 : 1;
    const ll = accountDisplayName(lhs).toLowerCase();
    const rl = accountDisplayName(rhs).toLowerCase();
    if (ll !== rl) return ll < rl ? -1 : 1;
    return lhs.id < rhs.id ? -1 : lhs.id > rhs.id ? 1 : 0;
  });
}

export function defaultAccounts(): ProviderAccount[] {
  return TRACKED_PROVIDERS.map((provider) => defaultAccount(provider));
}

/** Guarantees primary accounts exist, removes duplicates/invalid owners, and sorts deterministically. */
export function loadAccounts(stored: unknown): ProviderAccount[] {
  const result: ProviderAccount[] = [];
  const seen = new Set<string>();
  if (Array.isArray(stored)) {
    for (const item of stored) {
      if (!item || typeof item !== "object") continue;
      const raw = item as Record<string, unknown>;
      if (!isTrackedProvider(raw.provider)) continue;
      const rawID = typeof raw.id === "string" ? raw.id : "";
      if (isTrackedProvider(rawID) && rawID !== raw.provider) continue;
      if (rawID && seen.has(rawID)) continue;
      const account = normalizeAccount({
        id: rawID,
        provider: raw.provider,
        label: typeof raw.label === "string" ? raw.label : "",
        configDirectory: typeof raw.configDirectory === "string" ? raw.configDirectory : undefined,
        customDropInPath: typeof raw.customDropInPath === "string" ? raw.customDropInPath : undefined,
      });
      if (seen.has(account.id)) continue;
      seen.add(account.id);
      result.push(account);
    }
  }
  for (const provider of TRACKED_PROVIDERS) {
    if (!result.some((a) => a.provider === provider && isDefaultAccount(a))) {
      result.unshift(defaultAccount(provider));
    }
  }
  return sortAccounts(result);
}

export function addAccount(
  existing: ProviderAccount[],
  provider: TrackedProvider,
  label: string,
  configDirectory?: string,
  customDropInPath?: string,
): { accounts: ProviderAccount[]; account: ProviderAccount } | null {
  if (existing.filter((a) => a.provider === provider).length >= MAX_ACCOUNTS_PER_PROVIDER) return null;
  const account = normalizeAccount({
    id: makeID(provider),
    provider,
    label,
    configDirectory,
    customDropInPath,
  });
  return { accounts: sortAccounts([...existing, account]), account };
}

export function removeAccount(accounts: ProviderAccount[], id: string): ProviderAccount[] {
  const target = accounts.find((a) => a.id === id);
  if (!target || isDefaultAccount(target)) return accounts;
  return accounts.filter((a) => a.id !== id);
}

export function expandHome(path: string, home: string): string {
  const trimmed = path.trim();
  if (trimmed === "~") return home;
  if (trimmed.startsWith("~/")) return `${home.replace(/\/+$/, "")}/${trimmed.slice(2)}`;
  return trimmed;
}

export function providerAccent(settings: WidgetDisplaySettings, provider: TrackedProvider): string {
  const custom = settings.customAccentHex[provider];
  if (custom && isHexColor(custom)) {
    return custom.startsWith("#") ? custom : `#${custom}`;
  }
  return PROVIDERS[provider].accentHex;
}

export function emptySnapshot(settings: WidgetDisplaySettings = defaultSettings()): PaceSnapshot {
  return { generatedAt: null, providers: {}, isLiveData: false, settings };
}

export function quotaDisplayTitle(quota: ProviderQuota): string {
  if (quota.accountID === quota.provider) return PROVIDERS[quota.provider].displayName;
  const label = quota.accountLabel?.trim() || "Account";
  return `${PROVIDERS[quota.provider].displayName} · ${label}`;
}

export function quotaAccountBadgeLabel(quota: ProviderQuota): string | null {
  if (quota.accountID === quota.provider) return null;
  return quota.accountLabel?.trim() || "Account";
}

export function quotasFor(snapshot: PaceSnapshot, provider: TrackedProvider): ProviderQuota[] {
  return Object.values(snapshot.providers)
    .filter((q) => q.provider === provider)
    .sort((lhs, rhs) => {
      const ld = lhs.accountID === lhs.provider;
      const rd = rhs.accountID === rhs.provider;
      if (ld !== rd) return ld ? -1 : 1;
      const lt = quotaDisplayTitle(lhs).toLowerCase();
      const rt = quotaDisplayTitle(rhs).toLowerCase();
      if (lt !== rt) return lt < rt ? -1 : 1;
      return lhs.accountID < rhs.accountID ? -1 : lhs.accountID > rhs.accountID ? 1 : 0;
    });
}

export function quotaFor(snapshot: PaceSnapshot, provider: TrackedProvider, accountID?: string): ProviderQuota | undefined {
  if (accountID && snapshot.providers[accountID]) return snapshot.providers[accountID];
  if (snapshot.providers[provider]) return snapshot.providers[provider];
  const all = quotasFor(snapshot, provider);
  return all[0];
}

export function orderedProviders(snapshot: PaceSnapshot): ProviderQuota[] {
  const out: ProviderQuota[] = [];
  for (const provider of TRACKED_PROVIDERS) {
    if (!isProviderEnabled(snapshot.settings, provider)) continue;
    out.push(...quotasFor(snapshot, provider));
  }
  return out;
}

export function allAccounts(snapshot: PaceSnapshot): ProviderQuota[] {
  const out: ProviderQuota[] = [];
  for (const provider of TRACKED_PROVIDERS) out.push(...quotasFor(snapshot, provider));
  return out;
}

export function isStale(snapshot: PaceSnapshot, nowMs: number, thresholdMs = 45 * 60 * 1000): boolean {
  if (!snapshot.isLiveData || snapshot.generatedAt == null) return false;
  return nowMs - snapshot.generatedAt > thresholdMs;
}
