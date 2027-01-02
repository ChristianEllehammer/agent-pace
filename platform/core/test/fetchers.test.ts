import test from "node:test";
import assert from "node:assert/strict";
import {
  fetchAllAccounts,
  loadDropInQuota,
  defaultAccount,
  loadAccounts,
  defaultSettings,
  makeWindow,
  encodeNormalized,
  decodeNormalized,
  type HostAdapter,
  type FileReadResult,
} from "../src/index.ts";

const HOME = "/home/tester";
const HOUR = 3_600_000;
const DAY = 86_400_000;

interface FakeOptions {
  files?: Record<string, { text: string; mtimeMs: number }>;
  commands?: Record<string, (args: string[], opts?: { stdin?: string }) => { stdout: string; code?: number } | null>;
  http?: Record<string, { status: number; body: string }>;
  secrets?: Record<string, string>;
  keychain?: Record<string, string>;
  newestJsonl?: { path: string; mtimeMs: number } | null;
}

function makeHost(opts: FakeOptions, nowMs: number, clock?: { nowMs: number }): HostAdapter {
  return {
    platform: "linux",
    nowMs: () => clock?.nowMs ?? nowMs,
    homeDir: () => HOME,
    async readFile(path): Promise<FileReadResult | null> {
      const f = opts.files?.[path];
      return f ? { text: f.text, mtimeMs: f.mtimeMs } : null;
    },
    async listNewestJsonl() {
      return opts.newestJsonl ?? null;
    },
    async runCommand(binary, args, options) {
      const fn = opts.commands?.[binary];
      if (!fn) return null;
      const r = fn(args, options);
      if (!r) return null;
      return { stdout: r.stdout, code: r.code ?? 0 };
    },
    async httpGet(url, _headers, options) {
      const r = opts.http?.[url];
      void options;
      return r ? { status: r.status, body: r.body } : null;
    },
    async getSecret(key) {
      return opts.secrets?.[key] ?? null;
    },
    async setSecret(key, value) {
      opts.secrets ??= {};
      opts.secrets[key] = value;
    },
    async deleteSecret(key) {
      delete opts.secrets?.[key];
    },
    async keychainRead(service) {
      return opts.keychain?.[service] ?? null;
    },
  };
}

test("drop-in JSON hook builds quota with clamped values", async () => {
  const now = 1_700_000_000_000;
  const files = {
    [`${HOME}/.config/agentpace/providers/gemini.json`]: {
      text: JSON.stringify({
        sessionLeft: 88,
        sessionResetsAt: new Date(now + 2 * HOUR).toISOString(),
        weeklyLeft: 70,
        weeklyResetsAt: new Date(now + 3 * DAY).toISOString(),
      }),
      mtimeMs: now - 1000,
    },
  };
  const host = makeHost({ files }, now);
  const q = await loadDropInQuota(host, defaultAccount("gemini"), now);
  assert.ok(q);
  assert.equal(q!.session.leftPercent, 88);
  assert.ok(Math.abs(q!.session.timeLeftPercent - (2 / 5) * 100) < 1e-6);
  assert.equal(q!.weekly.leftPercent, 70);
  assert.equal(q!.updatedAt, now - 1000);
  assert.equal(q!.accountID, "gemini");
});

test("drop-in JSON rejects malformed or invalid-timing files", async () => {
  const now = 1_700_000_000_000;
  const files = {
    [`${HOME}/.config/agentpace/providers/cursor.json`]: {
      text: JSON.stringify({ sessionLeft: 50, sessionResetsAt: "not-a-date" }),
      mtimeMs: now - 1000,
    },
  };
  const host = makeHost({ files }, now);
  assert.equal(await loadDropInQuota(host, defaultAccount("cursor"), now), null);
});

test("in-app manual usage wins for Gemini/Cursor/Windsurf", async () => {
  const now = 1_700_000_000_000;
  const host = makeHost({}, now);
  const account = defaultAccount("cursor");
  const { quotas, results } = await fetchAllAccounts({
    accounts: [account],
    host,
    nowMs: now,
    inAppUsage: {
      cursor: {
        sessionLeft: 77,
        sessionResetsAt: now + 3 * HOUR,
        weeklyLeft: 55,
        weeklyResetsAt: now + 4 * DAY,
        updatedAt: now - 500,
      },
    },
  });
  assert.equal(quotas.length, 1);
  assert.equal(quotas[0].session.leftPercent, 77);
  assert.equal(results[0].source, "In-app usage");
  assert.equal(quotas[0].updatedAt, now - 500);
});

test("Claude uses fresh local statusline cache", async () => {
  const now = 1_700_000_000_000;
  const files = {
    [`${HOME}/.config/agentpace/claude-usage.json`]: {
      text: JSON.stringify({
        five_hour: { utilization: 12, resets_at: new Date(now + 4 * HOUR).toISOString() },
        seven_day: { utilization: 65, resets_at: new Date(now + 3 * DAY).toISOString() },
      }),
      mtimeMs: now - 5 * 60_000,
    },
  };
  const host = makeHost({ files }, now);
  const { quotas, results } = await fetchAllAccounts({ accounts: [defaultAccount("claude")], host, nowMs: now });
  assert.equal(results[0].source, "Claude local cache");
  assert.equal(quotas[0].session.leftPercent, 88);
  assert.equal(quotas[0].weekly.leftPercent, 35);
});

test("Claude falls back to credentials file + OAuth usage API when enabled", async () => {
  const now = 1_700_000_000_000;
  const files = {
    [`${HOME}/.claude/.credentials.json`]: {
      text: JSON.stringify({ claudeAiOauth: { accessToken: "tok-123" } }),
      mtimeMs: now - 1000,
    },
  };
  const body = JSON.stringify({
    five_hour: { utilization: 30, resets_at: new Date(now + 2 * HOUR).toISOString() },
    seven_day: { utilization: 50, resets_at: new Date(now + 5 * DAY).toISOString() },
  });
  const seenHeaders: Record<string, string>[] = [];
  const base = makeHost({ files, http: { "https://api.anthropic.com/api/oauth/usage": { status: 200, body } } }, now);
  const host: HostAdapter = {
    ...base,
    async httpGet(url, headers, options) {
      seenHeaders.push(headers);
      assert.equal(options?.bearerToken, "tok-123");
      return base.httpGet!(url, headers, options);
    },
  };
  // Without opt-in OAuth the API must not be called.
  const blocked = await fetchAllAccounts({ accounts: [defaultAccount("claude")], host, nowMs: now });
  assert.equal(blocked.results[0].quota, null);
  assert.equal(seenHeaders.length, 0);

  const { quotas, results } = await fetchAllAccounts({
    accounts: [defaultAccount("claude")],
    host,
    nowMs: now,
    preferences: { allowClaudeKeychainOAuth: true },
  });
  assert.equal(results[0].source, "Claude OAuth API");
  assert.equal(seenHeaders.length, 1);
  assert.equal(seenHeaders[0]["anthropic-beta"], "oauth-2025-04-20");
  assert.equal(quotas[0].session.leftPercent, 70);
  assert.equal(quotas[0].weekly.leftPercent, 50);
});

test("Codex reads active rollout JSONL and app-server fallback", async () => {
  const now = 1_700_000_000_000;
  const resetSec = Math.floor((now + 4 * HOUR) / 1000);
  const weeklyResetSec = Math.floor((now + 4 * DAY) / 1000);
  const logPath = `${HOME}/.codex/sessions/2026/12/19/rollout-test.jsonl`;
  const rollout = [
    JSON.stringify({ type: "session_meta" }),
    JSON.stringify({
      payload: {
        rate_limits: {
          primary: { used_percent: 1, window_minutes: 300, resets_at: resetSec },
          secondary: { used_percent: 85, window_minutes: 10080, resets_at: weeklyResetSec },
        },
      },
    }),
  ].join("\n");
  const files = { [logPath]: { text: rollout, mtimeMs: now - 10_000 } };
  const host = makeHost({ files, newestJsonl: { path: logPath, mtimeMs: now - 10_000 } }, now);
  const { quotas, results } = await fetchAllAccounts({ accounts: [defaultAccount("codex")], host, nowMs: now });
  assert.equal(results[0].source, "codex session log");
  assert.equal(quotas[0].session.leftPercent, 99);
  assert.equal(quotas[0].weekly.leftPercent, 15);

  // Stale log -> falls through to codex app-server
  const rl = JSON.stringify({
    id: 2,
    result: {
      rateLimits: {
        primary: { usedPercent: 20, windowDurationMins: 300, resetsAt: resetSec },
        secondary: { usedPercent: 40, windowDurationMins: 10080, resetsAt: weeklyResetSec },
      },
    },
  });
  const host2 = makeHost(
    {
      commands: { codex: (args, opts) => (args[0] === "app-server" && opts?.stdin?.includes("rateLimits") ? { stdout: `{"id":1}\n${rl}\n` } : null) },
    },
    now,
  );
  const second = await fetchAllAccounts({ accounts: [defaultAccount("codex")], host: host2, nowMs: now });
  assert.equal(second.results[0].source, "codex app-server");
  assert.equal(second.quotas[0].session.leftPercent, 80);
  assert.equal(second.quotas[0].weekly.leftPercent, 60);
});

test("Antigravity parses agy usage JSON", async () => {
  const now = 1_700_000_000_000;
  const stdinless = makeHost(
    {
      commands: {
        agy: (args) =>
          args[0] === "usage"
            ? {
                stdout: JSON.stringify({
                  status: "ok",
                  command: {
                    data: {
                      groups: [
                        { name: "Other", buckets: [] },
                        {
                          name: "Gemini Models",
                          buckets: [
                            { id: "5h", window: "5h", remaining_fraction: 0.92, reset_time: new Date(now + 4 * HOUR).toISOString() },
                            { id: "weekly", window: "weekly", remaining_fraction: 0.86, reset_time: new Date(now + 5 * DAY).toISOString() },
                          ],
                        },
                      ],
                    },
                  },
                }),
              }
            : null,
      },
    },
    now,
  );
  const { quotas, results } = await fetchAllAccounts({ accounts: [defaultAccount("antigravity")], host: stdinless, nowMs: now });
  assert.equal(results[0].source, "agy usage");
  assert.equal(quotas[0].session.leftPercent, 92);
  assert.equal(quotas[0].weekly.leftPercent, 86);
});

test("Copilot uses gh auth token and internal quota API", async () => {
  const now = 1_700_000_000_000;
  const resetAt = new Date(now + 10 * DAY).toISOString();
  const host = makeHost(
    {
      commands: { gh: (args) => (args.join(" ") === "auth token" ? { stdout: "gho_test\n" } : null) },
      http: {
        "https://api.github.com/copilot_internal/user": {
          status: 200,
          body: JSON.stringify({
            quota_reset_date_utc: resetAt,
            quota_snapshots: {
              chat: { unlimited: false, percent_remaining: 82 },
              premium_interactions: { unlimited: true, percent_remaining: 0 },
            },
          }),
        },
      },
    },
    now,
  );
  const { quotas, results } = await fetchAllAccounts({ accounts: [defaultAccount("copilot")], host, nowMs: now });
  assert.equal(results[0].source, "GitHub Copilot API");
  assert.equal(quotas[0].session.leftPercent, 82);
  assert.equal(quotas[0].weekly.leftPercent, 100);
  assert.equal(quotas[0].session.windowMinutes, 43200);
});

test("OpenRouter uses stored key and derives budget/credits windows", async () => {
  const now = 1_700_000_000_000;
  const host = makeHost(
    {
      secrets: { "agentpace.openrouter.openrouter": "sk-or-test" },
      http: {
        "https://openrouter.ai/api/v1/key": {
          status: 200,
          body: JSON.stringify({
            data: {
              free_model_daily_requests: { used: 5, limit: 20, remaining: 15 },
              effective_budget: {
                scope: "key_limit",
                limit_usd: 20,
                spend_usd: 5,
                remaining_usd: 15,
                reset_interval: "weekly",
              },
            },
          }),
        },
        "https://openrouter.ai/api/v1/credits": { status: 200, body: JSON.stringify({ data: { total_credits: 100, total_usage: 25 } }) },
      },
    },
    now,
  );
  const { quotas, results } = await fetchAllAccounts({ accounts: [defaultAccount("openrouter")], host, nowMs: now });
  assert.equal(results[0].source, "OpenRouter API");
  assert.equal(quotas[0].session.leftPercent, 75);
  assert.equal(quotas[0].session.label, "Today");
  assert.equal(quotas[0].session.resetsAt, Date.UTC(2023, 10, 15, 0, 0, 0, 0));
  assert.equal(quotas[0].weekly.leftPercent, 75);
  assert.equal(quotas[0].weekly.label, "Key limit");
  assert.equal(quotas[0].weekly.windowMinutes, 10080);
  assert.ok(quotas[0].weekly.resetsAt! > now);
});

test("OpenRouter reports missing key as unavailable and falls back to drop-in", async () => {
  const now = 1_700_000_000_000;
  const host = makeHost({}, now);
  const { results } = await fetchAllAccounts({ accounts: [defaultAccount("openrouter")], host, nowMs: now });
  assert.equal(results[0].quota, null);
  assert.equal(results[0].source, "Unavailable");

  const files = {
    [`${HOME}/.config/agentpace/providers/openrouter.json`]: {
      text: JSON.stringify({ sessionLeft: 60, weeklyLeft: 40 }),
      mtimeMs: now - 1000,
    },
  };
  const host2 = makeHost({ files }, now);
  const fallback = await fetchAllAccounts({ accounts: [defaultAccount("openrouter")], host: host2, nowMs: now });
  assert.equal(fallback.results[0].source, "Local JSON hook");
  assert.equal(fallback.quotas[0].session.leftPercent, 60);
});

test("extra accounts with dedicated config dirs read their own files", async () => {
  const now = 1_700_000_000_000;
  const accounts = loadAccounts([{ id: "claude-work", provider: "claude", label: "Work", configDirectory: "~/.claude-work" }]);
  const workDir = `${HOME}/.claude-work`;
  const files = {
    [`${workDir}/.credentials.json`]: { text: JSON.stringify({ claudeAiOauth: { accessToken: "work-tok" } }), mtimeMs: now - 1000 },
  };
  const host = makeHost(
    {
      files,
      http: {
        "https://api.anthropic.com/api/oauth/usage": {
          status: 200,
          body: JSON.stringify({ five_hour: { utilization: 10 }, seven_day: { utilization: 20 } }),
        },
      },
    },
    now,
  );
  const { quotas } = await fetchAllAccounts({
    accounts: accounts.filter((a) => a.id === "claude-work"),
    host,
    nowMs: now,
    preferences: { allowClaudeKeychainOAuth: true },
  });
  // extra accounts need a configDirectory and use local file + opt-in allowed per Swift; our fetch gates on allowClaudeKeychainOAuth
  assert.equal(quotas.length, 1);
  assert.equal(quotas[0].accountID, "claude-work");
  assert.equal(quotas[0].session.leftPercent, 90);
  assert.equal(quotas[0].accountLabel, "Work");
});

test("transient failures reuse previous quota for 15 minutes", async () => {
  const now = 1_700_000_000_000;
  const host = makeHost({}, now);
  const previous = {
    provider: "cursor" as const,
    accountID: "cursor",
    accountLabel: null,
    session: makeWindow({ label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 50, resetsAt: now + 2 * HOUR, nowMs: now }),
    weekly: makeWindow({ label: "Weekly", shortWindow: "7d", windowMinutes: 10080, leftPercent: 60, resetsAt: now + 3 * DAY, nowMs: now }),
    updatedAt: now - 10 * 60_000,
  };
  const { quotas } = await fetchAllAccounts({
    accounts: [defaultAccount("cursor")],
    host,
    nowMs: now,
    previous: [previous],
  });
  assert.equal(quotas.length, 1);
  assert.equal(quotas[0].session.leftPercent, 50);

  const stale = await fetchAllAccounts({
    accounts: [defaultAccount("cursor")],
    host,
    nowMs: now,
    previous: [{ ...previous, updatedAt: now - 20 * 60_000 }],
  });
  assert.equal(stale.quotas.length, 0);
});

test("Codex classifies Pro 100 Weekly-only, Go Monthly-only, and swapped windows by duration", async () => {
  const now = 1_700_000_000_000;
  const weeklyResetSec = Math.floor((now + 6 * DAY) / 1000);
  const monthlyResetSec = Math.floor((now + 20 * DAY) / 1000);
  const sessionResetSec = Math.floor((now + 3 * HOUR) / 1000);

  // 1. Pro 100 Weekly-only (primary window is 7d = 10080 mins, no secondary)
  const proHost = makeHost(
    {
      commands: {
        codex: (args, opts) =>
          args[0] === "app-server" && opts?.stdin?.includes("rateLimits")
            ? {
                stdout: `{"id":1}\n${JSON.stringify({
                  id: 2,
                  result: {
                    rateLimits: {
                      primary: { usedPercent: 40, windowDurationMins: 10080, resetsAt: weeklyResetSec },
                    },
                  },
                })}\n`,
              }
            : null,
      },
    },
    now,
  );
  const proRes = await fetchAllAccounts({ accounts: [defaultAccount("codex")], host: proHost, nowMs: now });
  assert.equal(proRes.quotas.length, 1);
  assert.equal(proRes.quotas[0].planWindowLayout, "weeklyOnly");
  assert.equal(proRes.quotas[0].weekly.leftPercent, 60);
  assert.equal(proRes.quotas[0].weekly.windowMinutes, 10080);
  assert.equal(proRes.quotas[0].session.resetsAt, null);

  // Round-trip through normalized snapshot schema v1
  const encoded = encodeNormalized(
    {
      generatedAt: now,
      providers: { codex: proRes.quotas[0] },
      isLiveData: true,
      settings: defaultSettings(),
      customProviders: [],
    },
    now,
  );
  const decoded = decodeNormalized(JSON.stringify(encoded), now);
  assert.ok(decoded);
  assert.equal(decoded!.providers.codex.planWindowLayout, "weeklyOnly");
  assert.equal(decoded!.providers.codex.weekly.leftPercent, 60);
  assert.equal(decoded!.providers.codex.session.resetsAt, null);

  // 2. Go Monthly-only (primary window is 30d = 43200 mins)
  const goHost = makeHost(
    {
      commands: {
        codex: (args, opts) =>
          args[0] === "app-server" && opts?.stdin?.includes("rateLimits")
            ? {
                stdout: `{"id":1}\n${JSON.stringify({
                  id: 2,
                  result: {
                    rateLimits: {
                      primary: { usedPercent: 25, windowDurationMins: 43200, resetsAt: monthlyResetSec },
                    },
                  },
                })}\n`,
              }
            : null,
      },
    },
    now,
  );
  const goRes = await fetchAllAccounts({ accounts: [defaultAccount("codex")], host: goHost, nowMs: now });
  assert.equal(goRes.quotas[0].planWindowLayout, "sessionOnly");
  assert.equal(goRes.quotas[0].session.label, "Monthly");
  assert.equal(goRes.quotas[0].session.shortWindow, "30d");
  assert.equal(goRes.quotas[0].session.leftPercent, 75);
  assert.equal(goRes.quotas[0].weekly.resetsAt, null);

  // 3. Swapped dual-window order (7d primary, 5h secondary)
  const swappedHost = makeHost(
    {
      commands: {
        codex: (args, opts) =>
          args[0] === "app-server" && opts?.stdin?.includes("rateLimits")
            ? {
                stdout: `{"id":1}\n${JSON.stringify({
                  id: 2,
                  result: {
                    rateLimits: {
                      primary: { usedPercent: 35, windowDurationMins: 10080, resetsAt: weeklyResetSec },
                      secondary: { usedPercent: 10, windowDurationMins: 300, resetsAt: sessionResetSec },
                    },
                  },
                })}\n`,
              }
            : null,
      },
    },
    now,
  );
  const swappedRes = await fetchAllAccounts({ accounts: [defaultAccount("codex")], host: swappedHost, nowMs: now });
  assert.equal(swappedRes.quotas[0].planWindowLayout, undefined);
  assert.equal(swappedRes.quotas[0].session.windowMinutes, 300);
  assert.equal(swappedRes.quotas[0].session.leftPercent, 90);
  assert.equal(swappedRes.quotas[0].weekly.windowMinutes, 10080);
  assert.equal(swappedRes.quotas[0].weekly.leftPercent, 65);
});
