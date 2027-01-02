import type { CommandOptions, FetchPreferences, HostAdapter, InAppUsageEntry } from "./host.ts";
import { PROVIDERS } from "./providers.ts";
import {
  accountDisplayName,
  expandHome,
  isDefaultAccount,
  type ProviderAccount,
  type ProviderQuota,
  type QuotaWindowMetrics,
  type TrackedProvider,
} from "./model.ts";
import { hasValidTiming, isValidEpoch, makeWindow, parseISO8601 } from "./pacing.ts";
import type { ProviderDataSource } from "./host.ts";

export const ALLOWED_HOSTS = new Set([
  "api.anthropic.com",
  "api.github.com",
  "openrouter.ai",
]);

export interface ProviderFetchResult {
  provider: TrackedProvider;
  accountID: string;
  accountLabel: string | null;
  quota: ProviderQuota | null;
  source: ProviderDataSource;
  elapsedMs: number;
  note: string | null;
}

export interface FetchAllOptions {
  accounts: ProviderAccount[];
  preferences?: FetchPreferences;
  host: HostAdapter;
  inAppUsage?: Record<string, InAppUsageEntry>;
  nowMs?: number;
  previous?: ProviderQuota[];
}

function accountLabelFor(account: ProviderAccount): string | null {
  return isDefaultAccount(account) ? null : accountDisplayName(account);
}

function quotaFor(account: ProviderAccount, session: QuotaWindowMetrics, weekly: QuotaWindowMetrics, updatedAt: number): ProviderQuota {
  return {
    provider: account.provider,
    accountID: account.id,
    accountLabel: accountLabelFor(account),
    session,
    weekly,
    updatedAt,
  };
}

function result(
  account: ProviderAccount,
  quota: ProviderQuota | null,
  source: ProviderDataSource,
  startMs: number,
  host: HostAdapter,
  note: string | null = null,
): ProviderFetchResult {
  return {
    provider: account.provider,
    accountID: account.id,
    accountLabel: accountLabelFor(account),
    quota,
    source,
    elapsedMs: Math.max(0, host.nowMs() - startMs),
    note,
  };
}

function sanitizeLabel(raw: unknown, fallback: string): string {
  if (typeof raw !== "string") return fallback;
  const cleaned = raw.replace(/[\u0000-\u001f\u007f-\u009f]/g, "").trim();
  return cleaned ? cleaned.slice(0, 32) : fallback;
}

function parseEpochLike(value: number | string | null | undefined): number | null {
  if (typeof value === "number") {
    if (!Number.isFinite(value)) return null;
    // Accept seconds or milliseconds transparently.
    return value < 1e12 ? value * 1000 : value;
  }
  if (typeof value === "string") return parseISO8601(value);
  return null;
}

function shortWindowLabel(minutes: number): string {
  if (minutes >= 40000) return "30d";
  if (minutes >= 1440) return `${Math.floor(minutes / 1440)}d`;
  return `${Math.max(1, Math.floor(minutes / 60))}h`;
}

function safeGet(
  host: HostAdapter,
  url: string,
  headers: Record<string, string>,
  options: { timeoutMs?: number; bearerToken?: string; maxBytes?: number },
) {
  if (!host.httpGet) return Promise.resolve(null);
  let parsed: URL;
  try {
    parsed = new URL(url);
  } catch {
    return Promise.resolve(null);
  }
  if (parsed.protocol !== "https:" || parsed.port !== "" || !ALLOWED_HOSTS.has(parsed.hostname) || parsed.username || parsed.password) {
    return Promise.resolve(null);
  }
  return host.httpGet(url, headers, options);
}

// MARK: - Generic drop-in JSON hook

interface DropInJSON {
  sessionLeft?: number;
  sessionResetsAt?: string;
  sessionWindowMinutes?: number;
  sessionLabel?: string;
  weeklyLeft?: number;
  weeklyResetsAt?: string;
  weeklyWindowMinutes?: number;
  weeklyLabel?: string;
}

export async function loadDropInQuota(
  host: HostAdapter,
  account: ProviderAccount,
  nowMs: number,
): Promise<ProviderQuota | null> {
  const path = expandHome(dropInPathFor(account), host.homeDir());
  const file = await host.readFile(path, { maxBytes: 65_536 });
  if (!file) return null;
  let d: DropInJSON;
  try {
    d = JSON.parse(file.text) as DropInJSON;
  } catch {
    return null;
  }
  if (!d || (d.sessionLeft == null && d.weeklyLeft == null)) return null;

  const build = (
    label: string,
    defaultMins: number,
    left: number | undefined,
    resetsStr: string | undefined,
    mins: number | undefined,
  ): QuotaWindowMetrics | null => {
    const l = Math.max(0, Math.min(100, left ?? 100));
    const m = mins ?? defaultMins;
    if (resetsStr != null && resetsStr.length > 64) return null;
    const r = resetsStr != null ? parseISO8601(resetsStr) : null;
    if (resetsStr != null && r == null) return null;
    if (!hasValidTiming(m, r, nowMs)) return null;
    const tl =
      r != null ? Math.max(0, Math.min(100, (Math.max(0, (r - nowMs) / 1000) / (m * 60)) * 100)) : l;
    return {
      label,
      shortWindow: shortWindowLabel(m),
      leftPercent: l,
      timeLeftPercent: tl,
      resetsAt: r,
      windowMinutes: m,
    };
  };

  if (!isValidEpoch(file.mtimeMs / 1000, nowMs)) return null;
  const session = build(
    sanitizeLabel(d.sessionLabel, "Session"),
    300,
    d.sessionLeft,
    d.sessionResetsAt,
    d.sessionWindowMinutes,
  );
  const weekly = build(
    sanitizeLabel(d.weeklyLabel, "Weekly"),
    10080,
    d.weeklyLeft,
    d.weeklyResetsAt,
    d.weeklyWindowMinutes,
  );
  if (!session || !weekly) return null;
  return quotaFor(account, session, weekly, file.mtimeMs);
}

function dropInPathFor(account: ProviderAccount): string {
  if (account.customDropInPath) return account.customDropInPath;
  if (isDefaultAccount(account)) return `~/.config/agentpace/providers/${account.provider}.json`;
  return `~/.config/agentpace/providers/${account.provider}/${account.id}.json`;
}

// MARK: - In-app manual usage (Gemini / Cursor / Windsurf / any account)

function fetchInAppUsage(
  host: HostAdapter,
  account: ProviderAccount,
  entry: InAppUsageEntry | undefined,
  nowMs: number,
  startMs: number,
): ProviderFetchResult | null {
  if (!entry) return null;
  const sessionReset = parseEpochLike(entry.sessionResetsAt);
  const weeklyReset = parseEpochLike(entry.weeklyResetsAt);
  if (sessionReset == null || weeklyReset == null) return null;
  if (!hasValidTiming(300, sessionReset, nowMs) || !hasValidTiming(10080, weeklyReset, nowMs)) return null;
  const session = makeWindow({
    label: "Session",
    shortWindow: "5h",
    windowMinutes: 300,
    leftPercent: entry.sessionLeft,
    resetsAt: sessionReset,
    nowMs,
  });
  const weekly = makeWindow({
    label: "Weekly",
    shortWindow: "7d",
    windowMinutes: 10080,
    leftPercent: entry.weeklyLeft,
    resetsAt: weeklyReset,
    nowMs,
  });
  const updatedAt = parseEpochLike(entry.updatedAt) ?? nowMs;
  return result(account, quotaFor(account, session, weekly, updatedAt), "In-app usage", startMs, host, null);
}

// MARK: - Codex (session rollout log -> app-server JSON-RPC -> latest log)

interface CodexWindow {
  used_percent?: number;
  usedPercent?: number;
  window_minutes?: number;
  windowDurationMins?: number;
  resets_at?: number;
  resetsAt?: number;
}

function makeCodexWindow(
  label: string,
  shortWindow: string,
  defaultMins: number,
  win: CodexWindow | undefined,
  nowMs: number,
): QuotaWindowMetrics | null {
  const used = win?.used_percent ?? win?.usedPercent ?? 0;
  const left = Math.max(0, Math.min(100, 100 - used));
  const mins = win?.window_minutes ?? win?.windowDurationMins ?? defaultMins;
  const resetSec = win?.resets_at ?? win?.resetsAt ?? null;
  const resetMs = resetSec != null && Number.isFinite(resetSec) ? resetSec * 1000 : null;
  if (!hasValidTiming(mins, resetMs, nowMs)) return null;
  return makeWindow({
    label,
    shortWindow,
    windowMinutes: mins,
    leftPercent: left,
    resetsAt: resetMs,
    nowMs,
  });
}

function formatCodexShortWindow(mins: number): string {
  if (mins % 1440 === 0) return `${mins / 1440}d`;
  if (mins % 60 === 0) return `${mins / 60}h`;
  return `${mins}m`;
}

function isCodexWeeklyMinutes(mins: number): boolean {
  return mins >= 6 * 1440 && mins <= 8 * 1440;
}

function isCodexMonthlyMinutes(mins: number): boolean {
  return mins >= 28 * 1440 && mins <= 31 * 1440;
}

function quotaFromCodexLimits(
  account: ProviderAccount,
  limits: { primary?: CodexWindow; secondary?: CodexWindow },
  updatedAt: number,
  nowMs: number,
): ProviderQuota | null {
  const present = [limits.primary, limits.secondary].filter((w): w is CodexWindow => w != null);
  if (present.length === 0) return null;

  if (present.length === 1) {
    const only = present[0];
    const mins = only.window_minutes ?? only.windowDurationMins ?? 300;
    if (isCodexWeeklyMinutes(mins)) {
      const weekly = makeCodexWindow("Weekly", formatCodexShortWindow(mins), mins, only, nowMs);
      if (!weekly) return null;
      const unusedSession = makeWindow({
        label: "Session",
        shortWindow: "5h",
        windowMinutes: 300,
        leftPercent: 100,
        resetsAt: null,
        nowMs,
      });
      return { ...quotaFor(account, unusedSession, weekly, updatedAt), planWindowLayout: "weeklyOnly" };
    }
    const label = isCodexMonthlyMinutes(mins) ? "Monthly" : "Session";
    const session = makeCodexWindow(label, formatCodexShortWindow(mins), mins, only, nowMs);
    if (!session) return null;
    const unusedWeekly = makeWindow({
      label: "Weekly",
      shortWindow: "7d",
      windowMinutes: 10080,
      leftPercent: 100,
      resetsAt: null,
      nowMs,
    });
    return { ...quotaFor(account, session, unusedWeekly, updatedAt), planWindowLayout: "sessionOnly" };
  }

  const first = present[0];
  const second = present[1];
  const firstMins = first.window_minutes ?? first.windowDurationMins ?? 300;
  const secondMins = second.window_minutes ?? second.windowDurationMins ?? 10080;
  const [sessionRaw, weeklyRaw] =
    isCodexWeeklyMinutes(firstMins) && !isCodexWeeklyMinutes(secondMins) ? [second, first] : [first, second];
  const sMins = sessionRaw.window_minutes ?? sessionRaw.windowDurationMins ?? 300;
  const wMins = weeklyRaw.window_minutes ?? weeklyRaw.windowDurationMins ?? 10080;
  const sLabel = isCodexMonthlyMinutes(sMins) ? "Monthly" : "Session";
  const session = makeCodexWindow(sLabel, formatCodexShortWindow(sMins), sMins, sessionRaw, nowMs);
  const weekly = makeCodexWindow("Weekly", formatCodexShortWindow(wMins), wMins, weeklyRaw, nowMs);
  if (!session || !weekly) return null;
  return quotaFor(account, session, weekly, updatedAt);
}

async function parseLatestCodexSessionLog(
  host: HostAdapter,
  account: ProviderAccount,
  nowMs: number,
  maxAgeMs?: number,
  recentDaysOnly?: boolean,
): Promise<{ quota: ProviderQuota; mtimeMs: number } | null> {
  if (!host.listNewestJsonl) return null;
  const codexRoot = account.configDirectory
    ? expandHome(account.configDirectory, host.homeDir())
    : `${host.homeDir().replace(/\/+$/, "")}/.codex`;
  const sessionsRoot = `${codexRoot}/sessions`;
  const newest = await host.listNewestJsonl(sessionsRoot, { recentDays: recentDaysOnly ? 2 : undefined, nowMs, maxAgeMs });
  if (!newest) return null;
  if (maxAgeMs != null && nowMs - newest.mtimeMs > maxAgeMs) return null;
  const file = await host.readFile(newest.path, { maxBytes: 262_144, tail: true });
  if (!file) return null;
  const lines = file.text.split("\n").reverse();
  for (const line of lines) {
    if (!line.includes('"rate_limits"')) continue;
    let ev: unknown;
    try {
      ev = JSON.parse(line);
    } catch {
      continue;
    }
    const limits = (ev as { payload?: { rate_limits?: { primary?: CodexWindow; secondary?: CodexWindow } } })?.payload
      ?.rate_limits;
    if (!limits) continue;
    const quota = quotaFromCodexLimits(account, limits, newest.mtimeMs, nowMs);
    if (quota) return { quota, mtimeMs: newest.mtimeMs };
  }
  return null;
}

async function fetchCodex(
  host: HostAdapter,
  account: ProviderAccount,
  prefs: FetchPreferences,
  nowMs: number,
  startMs: number,
): Promise<ProviderFetchResult> {
  const env: Record<string, string> = {};
  if (account.configDirectory) env.CODEX_HOME = expandHome(account.configDirectory, host.homeDir());

  const fresh = await parseLatestCodexSessionLog(host, account, nowMs, 120_000, true);
  if (fresh) return result(account, fresh.quota, "codex session log", startMs, host, "From active local session");

  if (prefs.credentialUseAllowed !== false && host.runCommand) {
    const rpc =
      '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"agentpace","version":"1.0"}}}\n' +
      '{"jsonrpc":"2.0","method":"initialized","params":{}}\n' +
      '{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}\n';
    const run = await host.runCommand("codex", ["app-server"], {
      stdin: rpc,
      timeoutMs: 6000,
      env,
      stopWhenLine: (line) => line.includes('"id":2') && line.includes('"rateLimits"'),
    });
    if (run?.stdout) {
      for (const line of run.stdout.split("\n")) {
        if (!line.includes('"id":2')) continue;
        try {
          const decoded = JSON.parse(line) as {
            result?: { rateLimits?: { primary?: CodexWindow; secondary?: CodexWindow } };
          };
          const limits = decoded.result?.rateLimits;
          if (!limits) continue;
          const quota = quotaFromCodexLimits(account, limits, nowMs, nowMs);
          if (quota) return result(account, quota, "codex app-server", startMs, host, null);
        } catch {
          // skip malformed line
        }
      }
    }
  }

  const latest = await parseLatestCodexSessionLog(host, account, nowMs, undefined, false);
  if (latest) return result(account, latest.quota, "codex session log", startMs, host, "From latest local session");

  return result(
    account,
    null,
    "Unavailable",
    startMs,
    host,
    prefs.credentialUseAllowed !== false ? "Install Codex CLI (`codex login`)" : "No local Codex quota log found",
  );
}

// MARK: - Antigravity (`agy usage --json`)

async function fetchAntigravity(
  host: HostAdapter,
  account: ProviderAccount,
  prefs: FetchPreferences,
  nowMs: number,
  startMs: number,
): Promise<ProviderFetchResult> {
  if (prefs.credentialUseAllowed === false) {
    return result(account, null, "Unavailable", startMs, host, "Credential-free mode is enabled");
  }
  if (!host.runCommand) {
    return result(account, null, "Unavailable", startMs, host, "Install Antigravity CLI (`agy login`)");
  }
  const run = await host.runCommand("agy", ["usage", "--json"], { timeoutMs: 8000 });
  if (run?.stdout) {
    try {
      const decoded = JSON.parse(run.stdout) as {
        command?: {
          data?: {
            groups?: Array<{
              name?: string;
              buckets?: Array<{
                id?: string;
                name?: string;
                window?: string;
                remaining_fraction?: number;
                reset_time?: string;
              }>;
            }>;
          };
        };
      };
      const groups = decoded.command?.data?.groups;
      if (groups) {
        const group = groups.find((g) => (g.name ?? "").toLowerCase().includes("gemini")) ?? groups[0];
        const buckets = group?.buckets;
        if (buckets) {
          const b5h = buckets.find((b) => b.window === "5h" || (b.id ?? "").includes("5h"));
          const bWk = buckets.find((b) => b.window === "weekly" || (b.id ?? "").includes("weekly"));
          const build = (label: string, short: string, defaultMins: number, bucket: typeof b5h) => {
            const left = Math.max(0, Math.min(100, (bucket?.remaining_fraction ?? 1.0) * 100));
            return makeWindow({
              label,
              shortWindow: short,
              windowMinutes: defaultMins,
              leftPercent: left,
              resetsAt: parseISO8601(bucket?.reset_time),
              nowMs,
            });
          };
          const session = build("Session", "5h", 300, b5h);
          const weekly = build("Weekly", "7d", 10080, bWk);
          return result(account, quotaFor(account, session, weekly, nowMs), "agy usage", startMs, host, null);
        }
      }
    } catch {
      // fall through
    }
  }
  return result(account, null, "Unavailable", startMs, host, "Run `agy login` to enable");
}

// MARK: - Claude (local statusline cache -> local credentials / keychain OAuth -> usage API)

interface ClaudeBucket {
  utilization?: number;
  resets_at?: string;
}

function makeClaudeQuota(
  account: ProviderAccount,
  decoded: { five_hour?: ClaudeBucket; seven_day?: ClaudeBucket },
  updatedAt: number,
  nowMs: number,
): ProviderQuota | null {
  if (!decoded.five_hour && !decoded.seven_day) return null;
  const build = (label: string, short: string, mins: number, bucket: ClaudeBucket | undefined) => {
    const left = Math.max(0, Math.min(100, 100 - (bucket?.utilization ?? 0)));
    return makeWindow({
      label,
      shortWindow: short,
      windowMinutes: mins,
      leftPercent: left,
      resetsAt: parseISO8601(bucket?.resets_at),
      nowMs,
    });
  };
  return quotaFor(
    account,
    build("Session", "5h", 300, decoded.five_hour),
    build("Weekly", "7d", 10080, decoded.seven_day),
    updatedAt,
  );
}

function claudeRoot(host: HostAdapter, account: ProviderAccount): string {
  return account.configDirectory
    ? expandHome(account.configDirectory, host.homeDir())
    : `${host.homeDir().replace(/\/+$/, "")}/.claude`;
}

async function loadClaudeLocalCache(
  host: HostAdapter,
  account: ProviderAccount,
  nowMs: number,
): Promise<ProviderQuota | null> {
  let url: string;
  if (isDefaultAccount(account)) {
    url = `${host.homeDir().replace(/\/+$/, "")}/.config/agentpace/claude-usage.json`;
  } else if (account.configDirectory) {
    url = `${expandHome(account.configDirectory, host.homeDir()).replace(/\/+$/, "")}/agentpace/claude-usage.json`;
  } else {
    return null;
  }
  const file = await host.readFile(url, { maxBytes: 65_536 });
  if (!file) return null;
  const age = nowMs - file.mtimeMs;
  if (age < 0 || age >= 30 * 60 * 1000) return null;
  try {
    return makeClaudeQuota(account, JSON.parse(file.text), file.mtimeMs, nowMs);
  } catch {
    return null;
  }
}

async function fetchClaude(
  host: HostAdapter,
  account: ProviderAccount,
  prefs: FetchPreferences,
  nowMs: number,
  startMs: number,
): Promise<ProviderFetchResult> {
  const cached = await loadClaudeLocalCache(host, account, nowMs);
  if (cached) return result(account, cached, "Claude local cache", startMs, host, null);

  const claudeOAuthEnabled = prefs.allowClaudeKeychainOAuth === true;
  let token: string | null = null;

  const credPath = `${claudeRoot(host, account).replace(/\/+$/, "")}/.credentials.json`;
  const file = await host.readFile(credPath, { maxBytes: 65_536 });
  if (file) {
    try {
      const env = JSON.parse(file.text) as { claudeAiOauth?: { accessToken?: string } };
      if (env.claudeAiOauth?.accessToken) token = env.claudeAiOauth.accessToken;
    } catch {
      // ignore
    }
  }

  if (!token && claudeOAuthEnabled && isDefaultAccount(account) && prefs.disableKeychainAccess !== true && host.keychainRead) {
    const secret = await host.keychainRead("Claude Code-credentials");
    if (secret) {
      try {
        const env = JSON.parse(secret) as { claudeAiOauth?: { accessToken?: string } };
        if (env.claudeAiOauth?.accessToken) token = env.claudeAiOauth.accessToken;
      } catch {
        // ignore
      }
    }
  }

  if (claudeOAuthEnabled && token) {
    const response = await safeGet(
      host,
      "https://api.anthropic.com/api/oauth/usage",
      { "anthropic-beta": "oauth-2025-04-20", "User-Agent": "AgentPace/1.0" },
      { bearerToken: token, timeoutMs: 8000, maxBytes: 65_536 },
    );
    if (response?.status === 200) {
      try {
        const decoded = JSON.parse(response.body) as { five_hour?: ClaudeBucket; seven_day?: ClaudeBucket };
        const quota = makeClaudeQuota(account, decoded, nowMs, nowMs);
        if (quota) return result(account, quota, "Claude OAuth API", startMs, host, null);
      } catch {
        // ignore
      }
    }
  }

  return result(
    account,
    null,
    "Unavailable",
    startMs,
    host,
    claudeOAuthEnabled ? "Re-authorize Claude in Settings" : "No fresh Claude usage cache found",
  );
}

// MARK: - GitHub Copilot (`gh auth token` + Copilot API)

const copilotTokenCache = new Map<string, { token: string; at: number }>();

async function fetchCopilot(
  host: HostAdapter,
  account: ProviderAccount,
  prefs: FetchPreferences,
  nowMs: number,
  startMs: number,
): Promise<ProviderFetchResult> {
  if (isDefaultAccount(account)) {
    const drop = await loadDropInQuota(host, account, nowMs);
    if (drop) return result(account, drop, "Local JSON hook", startMs, host, null);
  }
  if (prefs.credentialUseAllowed === false) {
    return result(account, null, "Unavailable", startMs, host, "Credential-free mode is enabled");
  }

  const cached = copilotTokenCache.get(account.id);
  let token: string | null = cached && nowMs - cached.at < 5 * 60 * 1000 ? cached.token : null;
  if (!token && host.runCommand) {
    const env: Record<string, string> = {};
    if (account.configDirectory) env.GH_CONFIG_DIR = expandHome(account.configDirectory, host.homeDir());
    const run = await host.runCommand("gh", ["auth", "token"], { timeoutMs: 3000, env });
    const resolved = run?.stdout?.trim();
    if (resolved) {
      token = resolved;
      copilotTokenCache.set(account.id, { token: resolved, at: nowMs });
    }
  }
  if (!token) return result(account, null, "Unavailable", startMs, host, null);

  const response = await safeGet(
    host,
    "https://api.github.com/copilot_internal/user",
    { "User-Agent": "AgentPace/1.0" },
    { bearerToken: token, timeoutMs: 2500, maxBytes: 65_536 },
  );
  if (response?.status === 200) {
    try {
      const decoded = JSON.parse(response.body) as {
        quota_reset_date_utc?: string;
        quota_snapshots?: {
          chat?: { unlimited?: boolean; percent_remaining?: number };
          premium_interactions?: { unlimited?: boolean; percent_remaining?: number };
        };
      };
      const snaps = decoded.quota_snapshots;
      if (snaps) {
        const resetsAt = parseISO8601(decoded.quota_reset_date_utc);
        const monthMins = 43200;
        const timeLeft =
          resetsAt != null
            ? Math.max(0, Math.min(100, (Math.max(0, (resetsAt - nowMs) / 1000) / (monthMins * 60)) * 100))
            : 50;
        const chatLeft = snaps.chat?.unlimited === true ? 100 : snaps.chat?.percent_remaining ?? 100;
        const premLeft = snaps.premium_interactions?.unlimited === true ? 100 : snaps.premium_interactions?.percent_remaining ?? 100;
        const session: QuotaWindowMetrics = {
          label: "Chat",
          shortWindow: "30d",
          leftPercent: chatLeft,
          timeLeftPercent: timeLeft,
          resetsAt,
          windowMinutes: monthMins,
        };
        const weekly: QuotaWindowMetrics = {
          label: "Premium",
          shortWindow: "30d",
          leftPercent: premLeft,
          timeLeftPercent: timeLeft,
          resetsAt,
          windowMinutes: monthMins,
        };
        return result(account, quotaFor(account, session, weekly, nowMs), "GitHub Copilot API", startMs, host, null);
      }
    } catch {
      // ignore
    }
  }
  return result(account, null, "Unavailable", startMs, host, null);
}

// MARK: - OpenRouter (keychain/browser-stored key -> Key & Credits API)

export function openRouterSecretKey(accountID: string): string {
  return `agentpace.openrouter.${accountID}`;
}

function nextOpenRouterReset(nowMs: number, interval: string): number | null {
  const d = new Date(nowMs);
  const y = d.getUTCFullYear();
  const m = d.getUTCMonth();
  const day = d.getUTCDate();
  switch (interval) {
    case "daily":
      return Date.UTC(y, m, day + 1, 0, 0, 0, 0);
    case "weekly": {
      // Week starts Monday 00:00 UTC.
      const dow = (new Date(Date.UTC(y, m, day)).getUTCDay() + 6) % 7; // Mon=0..Sun=6
      return Date.UTC(y, m, day - dow + 7, 0, 0, 0, 0);
    }
    case "monthly":
      return Date.UTC(y, m + 1, 1, 0, 0, 0, 0);
    default:
      return null;
  }
}

function openRouterInterval(interval: string | undefined): { minutes: number; short: string } {
  switch (interval) {
    case "daily":
      return { minutes: 1440, short: "24h" };
    case "weekly":
      return { minutes: 10080, short: "7d" };
    case "monthly":
      return { minutes: 43200, short: "30d" };
    default:
      return { minutes: 43200, short: "all" };
  }
}

async function fetchOpenRouter(
  host: HostAdapter,
  account: ProviderAccount,
  prefs: FetchPreferences,
  nowMs: number,
  startMs: number,
): Promise<ProviderFetchResult> {
  if (prefs.credentialUseAllowed === false) {
    return result(account, null, "Unavailable", startMs, host, "Credential-free mode is enabled");
  }
  const token = await host.getSecret(openRouterSecretKey(account.id));
  if (!token) {
    const drop = await loadDropInQuota(host, account, nowMs);
    if (drop) return result(account, drop, "Local JSON hook", startMs, host, null);
    return result(account, null, "Unavailable", startMs, host, null);
  }

  const [keyResponse, creditsResponse] = await Promise.all([
    safeGet(host, "https://openrouter.ai/api/v1/key", { "User-Agent": "AgentPace/1.0" }, { bearerToken: token, timeoutMs: 8000, maxBytes: 131_072 }),
    safeGet(host, "https://openrouter.ai/api/v1/credits", { "User-Agent": "AgentPace/1.0" }, { bearerToken: token, timeoutMs: 8000, maxBytes: 65_536 }),
  ]);

  if (!keyResponse) {
    return result(account, null, "Unavailable", startMs, host, "Could not reach OpenRouter. Check your connection and try again.");
  }
  if (keyResponse.status !== 200) {
    const note =
      keyResponse.status === 401 || keyResponse.status === 403
        ? "OpenRouter rejected this key. Reconnect OpenRouter to refresh it."
        : `OpenRouter returned HTTP ${keyResponse.status}. Try again shortly.`;
    return result(account, null, "Unavailable", startMs, host, note);
  }

  let keyData: {
    limit?: number;
    limitReset?: string;
    limit_reset?: string;
    limitRemaining?: number;
    limit_remaining?: number;
    usage?: number;
    usageWeekly?: number;
    usage_weekly?: number;
    effectiveBudget?: {
      scope?: string;
      limitUSD?: number;
      limit_usd?: number;
      spendUSD?: number;
      spend_usd?: number;
      remainingUSD?: number;
      remaining_usd?: number;
      resetInterval?: string;
      reset_interval?: string;
      resetsAt?: string;
      resets_at?: string;
    };
    effective_budget?: NonNullable<typeof keyData>["effectiveBudget"];
    budgets?: Array<Record<string, unknown>>;
    freeModelDailyRequests?: { used?: number; limit?: number; remaining?: number };
    free_model_daily_requests?: { used?: number; limit?: number; remaining?: number };
  } | null;
  try {
    keyData = (JSON.parse(keyResponse.body) as { data?: typeof keyData }).data ?? null;
  } catch {
    keyData = null;
  }
  if (!keyData) {
    return result(account, null, "Unavailable", startMs, host, "OpenRouter returned an unexpected response.");
  }

  let creditsData: { total_credits?: number; total_usage?: number } | null = null;
  if (creditsResponse?.status === 200) {
    try {
      creditsData = (JSON.parse(creditsResponse.body) as { data?: { total_credits?: number; total_usage?: number } }).data ?? null;
    } catch {
      creditsData = null;
    }
  }

  const timeLeft = (resetsAt: number | null, minutes: number, left: number) => {
    if (resetsAt == null) return left;
    const total = Math.max(1, minutes) * 60;
    return Math.max(0, Math.min(100, (Math.max(0, (resetsAt - nowMs) / 1000) / total) * 100));
  };

  const midnight = nextOpenRouterReset(nowMs, "daily");
  const free = keyData.freeModelDailyRequests ?? keyData.free_model_daily_requests;
  const freeLimit = Math.max(0, free?.limit ?? 0);
  const freeRemaining = Math.max(0, Math.min(freeLimit, free?.remaining ?? freeLimit));
  const freeLeft = freeLimit > 0 ? (freeRemaining / freeLimit) * 100 : 100;
  const session = makeWindow({
    label: "Today",
    shortWindow: "24h",
    windowMinutes: 1440,
    leftPercent: freeLeft,
    resetsAt: midnight,
    nowMs,
  });
  void timeLeft;

  const rawBudget =
    keyData.effectiveBudget ??
    keyData.effective_budget ??
    (Array.isArray(keyData.budgets) ? (keyData.budgets[0] as Record<string, unknown>) : undefined);
  const budget = rawBudget
    ? {
        scope: rawBudget.scope as string | undefined,
        limitUSD: (rawBudget.limitUSD ?? rawBudget.limit_usd) as number | undefined,
        spendUSD: (rawBudget.spendUSD ?? rawBudget.spend_usd) as number | undefined,
        remainingUSD: (rawBudget.remainingUSD ?? rawBudget.remaining_usd) as number | undefined,
        resetInterval: (rawBudget.resetInterval ?? rawBudget.reset_interval) as string | undefined,
        resetsAt: (rawBudget.resetsAt ?? rawBudget.resets_at) as string | undefined,
      }
    : undefined;

  let weekly: QuotaWindowMetrics;
  if (budget && budget.limitUSD != null && budget.limitUSD > 0) {
    const limit = budget.limitUSD;
    const remaining = Math.max(0, Math.min(limit, budget.remainingUSD ?? limit - (budget.spendUSD ?? 0)));
    const left = (remaining / limit) * 100;
    const { minutes, short } = openRouterInterval(budget.resetInterval);
    const resetsAt = parseISO8601(budget.resetsAt) ?? (budget.resetInterval ? nextOpenRouterReset(nowMs, budget.resetInterval) : null);
    const tleft = resetsAt != null ? Math.max(0, Math.min(100, (Math.max(0, (resetsAt - nowMs) / 1000) / (minutes * 60)) * 100)) : left;
    weekly = {
      label: budget.scope === "key_limit" ? "Key limit" : "Budget",
      shortWindow: short,
      leftPercent: left,
      timeLeftPercent: tleft,
      resetsAt,
      windowMinutes: minutes,
    };
  } else if (creditsData?.total_credits != null && creditsData.total_credits > 0) {
    const total = creditsData.total_credits;
    const remaining = Math.max(0, Math.min(total, total - (creditsData.total_usage ?? 0)));
    const left = (remaining / total) * 100;
    weekly = {
      label: "Credits",
      shortWindow: `$${remaining.toFixed(2)}`,
      leftPercent: left,
      timeLeftPercent: left,
      resetsAt: null,
      windowMinutes: 43200,
    };
  } else if (keyData.limit != null && keyData.limit > 0 && (keyData.limitRemaining ?? keyData.limit_remaining) != null) {
    const limit = keyData.limit;
    const remaining = Math.max(0, Math.min(limit, keyData.limitRemaining ?? keyData.limit_remaining ?? 0));
    const left = (remaining / limit) * 100;
    const limitReset = keyData.limitReset ?? keyData.limit_reset;
    const { minutes, short } = openRouterInterval(limitReset);
    const resetsAt = limitReset ? nextOpenRouterReset(nowMs, limitReset) : null;
    const tleft = resetsAt != null ? Math.max(0, Math.min(100, (Math.max(0, (resetsAt - nowMs) / 1000) / (minutes * 60)) * 100)) : left;
    weekly = {
      label: "Key limit",
      shortWindow: short,
      leftPercent: left,
      timeLeftPercent: tleft,
      resetsAt,
      windowMinutes: minutes,
    };
  } else {
    const spent = keyData.usageWeekly ?? keyData.usage_weekly ?? keyData.usage ?? 0;
    weekly = {
      label: "No cap",
      shortWindow: `$${spent.toFixed(2)}`,
      leftPercent: 100,
      timeLeftPercent: 100,
      resetsAt: null,
      windowMinutes: 43200,
    };
  }

  const note =
    !budget && creditsData == null && keyData.limit == null
      ? "No spend cap on this key. Set a key limit in OpenRouter to track a percentage."
      : null;
  return result(account, quotaFor(account, session, weekly, nowMs), "OpenRouter API", startMs, host, note);
}

// MARK: - Orchestration

async function fetchAccount(
  host: HostAdapter,
  account: ProviderAccount,
  prefs: FetchPreferences,
  nowMs: number,
  inAppUsage: Record<string, InAppUsageEntry>,
): Promise<ProviderFetchResult> {
  const startMs = host.nowMs();
  const supportsDedicatedConfig =
    account.provider === "codex" || account.provider === "claude" || account.provider === "copilot"
      ? isDefaultAccount(account) || !!account.configDirectory
      : false;

  const native = await (async (): Promise<ProviderFetchResult> => {
    switch (account.provider) {
      case "codex":
        return fetchCodex(host, account, prefs, nowMs, startMs);
      case "claude":
        return fetchClaude(host, account, prefs, nowMs, startMs);
      case "antigravity":
        return fetchAntigravity(host, account, prefs, nowMs, startMs);
      case "copilot":
        return fetchCopilot(host, account, prefs, nowMs, startMs);
      case "openrouter":
        return fetchOpenRouter(host, account, prefs, nowMs, startMs);
      case "gemini":
      case "cursor":
      case "windsurf": {
        const manual = fetchInAppUsage(host, account, inAppUsage[account.id], nowMs, startMs);
        if (manual) return manual;
        const drop = await loadDropInQuota(host, account, nowMs);
        if (drop) return result(account, drop, "Local JSON hook", startMs, host, null);
        return result(account, null, "Unavailable", startMs, host, null);
      }
    }
  })();

  if (!supportsDedicatedConfig || native.quota) return native;
  const drop = await loadDropInQuota(host, account, nowMs);
  if (drop) return result(account, drop, "Local JSON hook", startMs, host, null);
  return native;
}

export async function fetchAllAccounts(options: FetchAllOptions): Promise<{
  results: ProviderFetchResult[];
  quotas: ProviderQuota[];
}> {
  const prefs = options.preferences ?? {};
  const nowMs = options.nowMs ?? options.host.nowMs();
  const inAppUsage = options.inAppUsage ?? {};
  const results = await Promise.all(
    options.accounts.map(async (account) => {
      const r = await fetchAccount(options.host, account, prefs, nowMs, inAppUsage);
      if (r.quota) {
        const valid =
          hasValidTiming(r.quota.session.windowMinutes, r.quota.session.resetsAt, nowMs) &&
          hasValidTiming(r.quota.weekly.windowMinutes, r.quota.weekly.resetsAt, nowMs) &&
          (r.quota.updatedAt == null || isValidEpoch(r.quota.updatedAt / 1000, nowMs));
        if (!valid) {
          return { ...r, quota: null, source: "Unavailable" as ProviderDataSource, note: "Invalid quota timing" };
        }
      }
      return r;
    }),
  );

  const quotas: ProviderQuota[] = [];
  const have = new Set<string>();
  for (const r of results) {
    if (r.quota) {
      quotas.push(r.quota);
      have.add(r.accountID);
    }
  }
  const configured = new Set(options.accounts.map((a) => a.id));
  if (options.previous) {
    for (const q of options.previous) {
      if (!have.has(q.accountID) && configured.has(q.accountID)) {
        const lastUpdated = q.updatedAt ?? null;
        if (lastUpdated != null && nowMs - lastUpdated <= 15 * 60 * 1000) {
          quotas.push(q);
          have.add(q.accountID);
        }
      }
    }
  }
  return { results, quotas };
}

/** Exposed for tests and diagnostics. */
export function providerDisplayName(provider: TrackedProvider): string {
  return PROVIDERS[provider].displayName;
}

export const _testHelpers = {
  makeCodexWindow,
  quotaFromCodexLimits,
  makeClaudeQuota,
  nextOpenRouterReset,
  shortWindowLabel,
  fetchInAppUsage,
  parseEpochLike,
  type: undefined as unknown as CommandOptions,
};
