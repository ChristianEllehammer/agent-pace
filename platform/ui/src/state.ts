import {
  decodeSettings,
  defaultAccounts,
  defaultSettings,
  loadAccounts,
  type HostAdapter,
  type InAppUsageEntry,
  type ProviderAccount,
  type ProviderFetchResult,
  type ProviderQuota,
  type WidgetDisplaySettings,
} from "@agentpace/core";
import { readAppStateRaw, writeAppStateRaw } from "./host.ts";

export interface AppState {
  settings: WidgetDisplaySettings;
  accounts: ProviderAccount[];
  inAppUsage: Record<string, InAppUsageEntry>;
  allowClaudeOAuth: boolean;
  theme: "dark" | "light";
  lastQuotas: ProviderQuota[];
  lastGeneratedAt: number | null;
  lastResults: ProviderFetchResult[];
}

export function defaultAppState(): AppState {
  return {
    settings: defaultSettings(),
    accounts: defaultAccounts(),
    inAppUsage: {},
    allowClaudeOAuth: false,
    theme: "dark",
    lastQuotas: [],
    lastGeneratedAt: null,
    lastResults: [],
  };
}

export async function loadAppState(_host: HostAdapter): Promise<AppState> {
  const raw = await readAppStateRaw();
  if (!raw) return defaultAppState();
  try {
    const parsed = JSON.parse(raw) as Partial<AppState>;
    const defaults = defaultAppState();
    return {
      settings: decodeSettings(parsed.settings),
      accounts: loadAccounts(parsed.accounts),
      inAppUsage: parsed.inAppUsage && typeof parsed.inAppUsage === "object" ? parsed.inAppUsage : {},
      allowClaudeOAuth: parsed.allowClaudeOAuth === true,
      theme: parsed.theme === "light" ? "light" : "dark",
      lastQuotas: Array.isArray(parsed.lastQuotas) ? parsed.lastQuotas : [],
      lastGeneratedAt: typeof parsed.lastGeneratedAt === "number" ? parsed.lastGeneratedAt : null,
      lastResults: Array.isArray(parsed.lastResults) ? parsed.lastResults : defaults.lastResults,
    };
  } catch {
    return defaultAppState();
  }
}

export async function saveAppState(_host: HostAdapter, state: AppState): Promise<void> {
  await writeAppStateRaw(JSON.stringify(state));
}

export function applyTheme(theme: "dark" | "light"): void {
  if (typeof document !== "undefined") {
    document.documentElement.dataset.theme = theme;
  }
}

export function accountByID(state: AppState, accountID: string | undefined): ProviderAccount | undefined {
  if (!accountID) return state.accounts[0];
  return state.accounts.find((a) => a.id === accountID);
}

export function quotaToMap(quotas: ProviderQuota[]): Record<string, ProviderQuota> {
  const map: Record<string, ProviderQuota> = {};
  for (const q of quotas) map[q.accountID] = q;
  return map;
}

export function formatRelativeTime(fromMs: number | null, nowMs: number): string {
  if (!fromMs) return "never";
  const diff = Math.max(0, Math.floor((nowMs - fromMs) / 1000));
  if (diff < 5) return "just now";
  if (diff < 60) return `${diff}s ago`;
  if (diff < 3600) return `${Math.floor(diff / 60)}m ago`;
  if (diff < 86400) return `${Math.floor(diff / 3600)}h ago`;
  return `${Math.floor(diff / 86400)}d ago`;
}
