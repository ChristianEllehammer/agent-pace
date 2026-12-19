import { useCallback, useEffect, useMemo, useRef, useState } from "preact/hooks";
import {
  PRESETS,
  PRIMARY_PROVIDERS,
  PROVIDERS,
  TRACKED_PROVIDERS,
  addAccount,
  applyPreset,
  buildLiveSnapshot,
  decodeNormalized,
  decodeSettings,
  defaultSettings,
  demoSnapshot,
  displayedPercent,
  effectiveThresholds,
  effectiveTimeLeftPercent,
  encodeNormalized,
  fetchAllAccounts,
  formattedReset,
  forecastSummary,
  isDefaultAccount,
  isProviderEnabled,
  loadAccounts,
  makeWindow,
  openRouterSecretKey,
  orderedProviders,
  paceBadgeLong,
  paceDelta,
  providerAccent,
  quotaDisplayTitle,
  removeAccount,
  resetClockString,
  setProviderEnabled,
  sortAccounts,
  statusForDelta,
  type FetchPreferences,
  type HostAdapter,
  type InAppUsageEntry,
  type PaceSnapshot,
  type ProviderAccount,
  type ProviderFetchResult,
  type ProviderQuota,
  type TrackedProvider,
  type WidgetDisplaySettings,
} from "@agentpace/core";
import { createHost, isDesktop, readAppStateRaw, tauriInvoke } from "./host.ts";
import { NavIcon, ProviderGlyph, ProviderIcon } from "./icons.tsx";
import {
  WIDGET_LAYOUTS,
  WidgetRenderer,
  type WidgetLayout,
} from "./widgets.tsx";
import {
  applyTheme,
  defaultAppState,
  formatRelativeTime,
  loadAppState,
  quotaToMap,
  saveAppState,
  type AppState,
} from "./state.ts";

type Page = "overview" | "widgets" | "providers" | "lab" | "settings" | "sync";

const PAGE_META: Record<Page, { title: string; subtitle: string }> = {
  overview: { title: "Overview", subtitle: "Live quota pace across every connected provider." },
  widgets: { title: "Widgets", subtitle: "Six native layouts, tuned and ready to pin." },
  providers: { title: "Providers", subtitle: "Connect accounts and enter manual usage where needed." },
  lab: { title: "Pacing Lab", subtitle: "What-if sliders for remaining quota and elapsed window." },
  settings: { title: "Settings", subtitle: "Presets, visibility toggles, format and pacing rules." },
  sync: { title: "Snapshot Sync", subtitle: "Import and export the zero-PII Apple-compatible snapshot." },
};

function Segmented<T extends string>({
  options,
  value,
  onChange,
  ariaLabel,
}: {
  options: readonly { value: T; label: string }[];
  value: T;
  onChange: (value: T) => void;
  ariaLabel?: string;
}) {
  return (
    <div className="segmented" role="group" aria-label={ariaLabel}>
      {options.map((opt) => (
        <button
          key={opt.value}
          type="button"
          class={opt.value === value ? "active" : ""}
          aria-pressed={opt.value === value}
          onClick={() => onChange(opt.value)}
        >
          {opt.label}
        </button>
      ))}
    </div>
  );
}

function Toggle({
  checked,
  onChange,
  label,
  description,
}: {
  checked: boolean;
  onChange: (checked: boolean) => void;
  label: string;
  description?: string;
}) {
  return (
    <label className="toggle-row">
      <span>
        <strong>{label}</strong>
        {description && <small>{description}</small>}
      </span>
      <input type="checkbox" checked={checked} onChange={(e) => onChange((e.target as HTMLInputElement).checked)} />
      <span className="toggle-track" aria-hidden="true">
        <span className="toggle-thumb" />
      </span>
    </label>
  );
}

function SliderField({
  label,
  value,
  onChange,
  min = 0,
  max = 100,
  suffix = "%",
  step = 1,
}: {
  label: string;
  value: number;
  onChange: (value: number) => void;
  min?: number;
  max?: number;
  suffix?: string;
  step?: number;
}) {
  return (
    <label className="slider-field">
      <span className="slider-label">
        <span>{label}</span>
        <strong>
          {Math.round(value)}
          {suffix}
        </strong>
      </span>
      <input
        type="range"
        min={min}
        max={max}
        step={step}
        value={value}
        onInput={(e) => onChange(Number((e.target as HTMLInputElement).value))}
      />
    </label>
  );
}

/** Returns live snapshot when quotas exist, otherwise a balanced demo snapshot. */
function useSnapshot(state: AppState | null, nowMs: number): { snapshot: PaceSnapshot; isDemo: boolean } {
  return useMemo(() => {
    const settings = state?.settings ?? defaultSettings();
    if (state && state.lastQuotas.length > 0) {
      return {
        snapshot: buildLiveSnapshot(state.lastQuotas, {
          nowMs,
          generatedAt: state.lastGeneratedAt ?? nowMs,
          settings,
        }),
        isDemo: false,
      };
    }
    return { snapshot: demoSnapshot("Balanced", nowMs, settings), isDemo: true };
  }, [state?.lastQuotas, state?.lastGeneratedAt, state?.settings, nowMs]);
}

function buildTrayTitle(quotas: ProviderQuota[], settings: WidgetDisplaySettings, nowMs: number): { title: string; tooltip: string } {
  const visible = quotas.filter((q) => isProviderEnabled(settings, q.provider)).slice(0, 2);
  if (visible.length === 0) return { title: "AgentPace", tooltip: "AgentPace — no quota data yet" };
  const parts: string[] = [];
  for (const q of visible) {
    const s = paceDelta(q.session, nowMs, settings.paceSchedule);
    const signed = s > 0 ? `+${s}` : `${s}`;
    parts.push(`${Math.round(displayedPercent(q.session, settings.showUsedPercent))}% ${s >= 0 ? "▮" : "▯"}${signed}%`);
  }
  const title = parts.join("  ");
  const tooltip = visible
    .map((q) => `${quotaDisplayTitle(q)} · ${Math.round(q.session.leftPercent)}% left, resets ${formattedReset(q.session, nowMs, settings)}`)
    .join("\n");
  return { title, tooltip };
}

// MARK: - App shell

export function App() {
  const hostRef = useRef<HostAdapter | null>(null);
  if (!hostRef.current) hostRef.current = createHost();
  const host = hostRef.current;

  const [state, setState] = useState<AppState | null>(null);
  const [page, setPage] = useState<Page>(() => {
    const p = new URLSearchParams(window.location.search).get("page");
    if (p === "overview" || p === "widgets" || p === "providers" || p === "lab" || p === "settings" || p === "sync") return p;
    return "overview";
  });
  const [nowMs, setNowMs] = useState(() => Date.now());
  const [refreshing, setRefreshing] = useState(false);
  const [refreshError, setRefreshError] = useState<string | null>(null);
  const [toast, setToast] = useState<string | null>(null);
  const [selectedAccount, setSelectedAccount] = useState<string>("codex");
  const [layout, setLayout] = useState<WidgetLayout>("pace-bars");

  const saveTimer = useRef<number | null>(null);
  const loadedRef = useRef(false);

  // Load persisted state once.
  useEffect(() => {
    let cancelled = false;
    loadAppState(host).then((s) => {
      if (cancelled) return;
      setState(s);
      applyTheme(s.theme);
      loadedRef.current = true;
      if (s.accounts.length > 0) setSelectedAccount(s.lastQuotas[0]?.accountID ?? s.accounts[0].id);
      void doRefresh(s);
    });
    return () => {
      cancelled = true;
    };
  }, []);

  // Live countdown clock.
  useEffect(() => {
    const t = window.setInterval(() => setNowMs(Date.now()), 15_000);
    return () => window.clearInterval(t);
  }, []);

  // Persist state with a short debounce.
  useEffect(() => {
    if (!state || !loadedRef.current) return;
    if (saveTimer.current) window.clearTimeout(saveTimer.current);
    saveTimer.current = window.setTimeout(() => {
      void saveAppState(host, state);
    }, 250);
    return () => {
      if (saveTimer.current) window.clearTimeout(saveTimer.current);
    };
  }, [state]);

  const doRefresh = useCallback(
    async (override?: AppState, silent = false) => {
      const source = override ?? state;
      if (!source) return;
      if (!silent) setRefreshing(true);
      setRefreshError(null);
      try {
        const now = Date.now();
        const preferences: FetchPreferences = {
          allowClaudeKeychainOAuth: source.allowClaudeOAuth === true,
          credentialUseAllowed: true,
        };
        const { results, quotas } = await fetchAllAccounts({
          accounts: source.accounts,
          host,
          preferences,
          inAppUsage: source.inAppUsage,
          nowMs: now,
          previous: source.lastQuotas,
        });
        const generatedAt = quotas.length > 0 ? now : source.lastGeneratedAt;
        setState((prev) => {
          if (!prev) return prev;
          const next: AppState = { ...prev, lastQuotas: quotas, lastGeneratedAt: generatedAt, lastResults: results };
          void saveAppState(host, next);
          return next;
        });
      } catch (err) {
        setRefreshError(err instanceof Error ? err.message : "Refresh failed");
      } finally {
        setRefreshing(false);
      }
    },
    [host, state],
  );

  const { snapshot, isDemo } = useSnapshot(state, nowMs);
  const quotas = useMemo(() => orderedProviders(snapshot), [snapshot]);

  // Update the desktop tray readout when quota data or settings change.
  useEffect(() => {
    if (!isDesktop() || !state || state.lastQuotas.length === 0) return;
    const { title, tooltip } = buildTrayTitle(state.lastQuotas, state.settings, nowMs);
    tauriInvoke("update_tray", { title, tooltip }).catch(() => undefined);
  }, [state?.lastQuotas, state?.settings, isDemo]);

  // Keep the widget preview pointed at an account with data when quotas arrive or change.
  useEffect(() => {
    if (!state || state.lastQuotas.length === 0) return;
    if (state.lastQuotas.some((q) => q.accountID === selectedAccount)) return;
    const first = state.lastQuotas[0];
    if (state.accounts.some((a) => a.id === first.accountID)) {
      setSelectedAccount(first.accountID);
    }
  }, [state?.lastQuotas, state?.accounts, selectedAccount]);

  // Refresh when the tray or another window asks for it, and support in-app navigation events.
  useEffect(() => {
    const onMessage = (ev: Event) => {
      const detail = (ev as CustomEvent).detail;
      if (detail === "refresh") void doRefresh();
    };
    const onNavigate = (ev: Event) => {
      const target = (ev as CustomEvent).detail;
      if (typeof target === "string" && target in PAGE_META) setPage(target as Page);
    };
    window.addEventListener("agentpace-refresh", onMessage);
    window.addEventListener("agentpace-navigate", onNavigate);
    return () => {
      window.removeEventListener("agentpace-refresh", onMessage);
      window.removeEventListener("agentpace-navigate", onNavigate);
    };
  }, [doRefresh]);

  const showToast = (msg: string) => {
    setToast(msg);
    window.setTimeout(() => setToast((cur) => (cur === msg ? null : cur)), 2600);
  };

  const updateSettings = (updater: (s: WidgetDisplaySettings) => WidgetDisplaySettings) => {
    setState((prev) => (prev ? { ...prev, settings: updater(prev.settings) } : prev));
  };

  const setTheme = (theme: "dark" | "light") => {
    applyTheme(theme);
    setState((prev) => (prev ? { ...prev, theme } : prev));
  };

  if (!state) {
    return (
      <div className="boot-screen">
        <div className="boot-mark">A</div>
        <p>Loading AgentPace…</p>
      </div>
    );
  }

  // Ensure the selected account exists; fall back to the first account.
  const effectiveAccount = state.accounts.find((a) => a.id === selectedAccount) ?? state.accounts[0];
  const accountQuotas = effectiveAccount
    ? quotas.filter((q) => q.provider === effectiveAccount.provider)
    : quotas;

  return (
    <div className="app-shell">
      <aside className="sidebar">
        <div className="brand">
          <span className="brand-mark">
            <span>A</span>
          </span>
          <div>
            <strong>AgentPace</strong>
            <small>Cross-platform Studio</small>
          </div>
        </div>
        <nav className="nav" aria-label="Sections">
          {(Object.keys(PAGE_META) as Page[]).map((id) => (
            <button
              key={id}
              type="button"
              class={`nav-item ${page === id ? "active" : ""}`}
              onClick={() => setPage(id)}
              title={PAGE_META[id].subtitle}
            >
              <NavIcon name={id} />
              <span>{PAGE_META[id].title}</span>
            </button>
          ))}
        </nav>
        <div className="sidebar-footer">
          <button type="button" className="theme-toggle" onClick={() => setTheme(state.theme === "dark" ? "light" : "dark")}>
            <span>{state.theme === "dark" ? "☾" : "☀"}</span>
            {state.theme === "dark" ? "Dark" : "Light"} mode
          </button>
          <span className="platform-pill">{isDesktop() ? `Desktop · ${host.platform ?? "native"}` : "Web · PWA"}</span>
          <small>v0.1.0 · MIT</small>
        </div>
      </aside>

      <main className="main">
        <header className="topbar">
          <div>
            <h1>{PAGE_META[page].title}</h1>
            <p>{PAGE_META[page].subtitle}</p>
          </div>
          <div className="topbar-actions">
            {isDemo && <span className="demo-pill">Demo data</span>}
            {refreshError && <span className="error-pill" title={refreshError}>Refresh failed</span>}
            <span className="updated-at" title="Last refresh">
              Updated {formatRelativeTime(state.lastGeneratedAt, nowMs)}
            </span>
            <button type="button" class="btn primary" onClick={() => void doRefresh()} disabled={refreshing}>
              <span class={refreshing ? "spin" : ""}>↻</span> {refreshing ? "Refreshing…" : "Refresh"}
            </button>
          </div>
        </header>

        <div class="page-body">
          {page === "overview" && (
            <OverviewPage
              snapshot={snapshot}
              quotas={quotas}
              nowMs={nowMs}
              state={state}
              isDemo={isDemo}
              results={state.lastResults}
              onRefresh={() => void doRefresh()}
              onOpenWidgets={() => {
                setLayout("pace-bars");
                setPage("widgets");
              }}
              onOpenProviders={() => setPage("providers")}
            />
          )}
          {page === "widgets" && (
            <WidgetsPage
              snapshot={snapshot}
              quotas={quotas}
              accountQuotas={accountQuotas}
              effectiveAccount={effectiveAccount}
              accounts={state.accounts}
              nowMs={nowMs}
              isDemo={isDemo}
              layout={layout}
              setLayout={setLayout}
              selectedAccount={selectedAccount}
              setSelectedAccount={setSelectedAccount}
              settings={state.settings}
              updateSettings={updateSettings}
              showToast={showToast}
            />
          )}
          {page === "providers" && (
            <ProvidersPage
              state={state}
              setState={setState}
              host={host}
              nowMs={nowMs}
              doRefresh={doRefresh}
              showToast={showToast}
              selectedAccount={selectedAccount}
              setSelectedAccount={setSelectedAccount}
            />
          )}
          {page === "lab" && <PacingLabPage settings={state.settings} />}
          {page === "settings" && <SettingsPage settings={state.settings} updateSettings={updateSettings} showToast={showToast} />}
          {page === "sync" && (
            <SyncPage
              snapshot={snapshot}
              isDemo={isDemo}
              nowMs={nowMs}
              setState={setState}
              showToast={showToast}
              host={host}
            />
          )}
        </div>
      </main>
      {toast && <div class="toast">{toast}</div>}
    </div>
  );
}

// MARK: - Overview

function OverviewPage({
  snapshot,
  quotas,
  nowMs,
  state,
  isDemo,
  results,
  onRefresh,
  onOpenWidgets,
  onOpenProviders,
}: {
  snapshot: PaceSnapshot;
  quotas: ProviderQuota[];
  nowMs: number;
  state: AppState;
  isDemo: boolean;
  results: ProviderFetchResult[];
  onRefresh: () => void;
  onOpenWidgets: () => void;
  onOpenProviders: () => void;
}) {
  const settings = snapshot.settings;
  const goodCount = quotas.filter((q) => statusForDelta(paceDelta(q.session, nowMs, settings.paceSchedule)) === "good").length;
  const hotCount = quotas.filter((q) => statusForDelta(paceDelta(q.session, nowMs, settings.paceSchedule)) === "hot").length;
  const nextReset = quotas
    .map((q) => q.session.resetsAt)
    .filter((v): v is number => typeof v === "number" && v > nowMs)
    .sort((a, b) => a - b)[0];

  return (
    <div className="stack-lg">
      {isDemo && (
        <div className="banner info">
          <div>
            <strong>Showing demo quota data</strong>
            <p>
              Connect a provider or enter manual usage to see live numbers. On desktop, AgentPace reads the Codex,
              Antigravity and Copilot CLIs plus local Claude credentials; web is manual-entry and API-key only.
            </p>
          </div>
          <button type="button" className="btn subtle" onClick={onOpenProviders}>
            Connect providers
          </button>
        </div>
      )}

      <section className="summary-strip">
        <div className="summary-card">
          <span>Tracked accounts</span>
          <strong>{state.accounts.length}</strong>
          <small>{quotas.length} with live quota data</small>
        </div>
        <div className="summary-card">
          <span>Session pace</span>
          <strong className={hotCount > 0 ? "text-hot" : "text-good"}>{hotCount > 0 ? `${hotCount} over pace` : `${goodCount} under pace`}</strong>
          <small>Across visible accounts</small>
        </div>
        <div className="summary-card">
          <span>Next reset</span>
          <strong>{nextReset ? formattedReset({ label: "Session", shortWindow: "5h", leftPercent: 0, timeLeftPercent: 0, resetsAt: nextReset, windowMinutes: 300 }, nowMs, settings) : "--"}</strong>
          <small>{nextReset ? resetClockString({ label: "Session", shortWindow: "5h", leftPercent: 0, timeLeftPercent: 0, resetsAt: nextReset, windowMinutes: 300 }, nowMs, settings.use24HourClock) : "No upcoming reset"}</small>
        </div>
        <div className="summary-card">
          <span>Pacing schedule</span>
          <strong>{settings.paceSchedule === "5 Workdays (Mon-Fri)" ? "5 workdays" : "7 days"}</strong>
          <small>{settings.showUsedPercent ? "Used %" : "Remaining %"} · {settings.colorTheme}</small>
        </div>
      </section>

      <section className="section-head">
        <div>
          <h2>Accounts</h2>
          <p>Each card follows your widget visibility rules.</p>
        </div>
        <div className="row gap-sm">
          <button type="button" className="btn subtle" onClick={onOpenWidgets}>Open widgets</button>
          <button type="button" className="btn subtle" onClick={onRefresh}>Refresh now</button>
        </div>
      </section>

      <div className="account-grid">
        {quotas.map((quota) => (
          <AccountCard key={quota.accountID} quota={quota} nowMs={nowMs} settings={settings} />
        ))}
      </div>

      {results.length > 0 && (
        <section className="panel">
          <div className="panel-head">
            <div>
              <h2>Data sources</h2>
              <p>Last fetch per account, with latency and notes.</p>
            </div>
            <button type="button" className="btn subtle" onClick={onRefresh}>Re-probe</button>
          </div>
          <div className="source-list">
            {results.map((r) => (
              <div className="source-row" key={r.accountID}>
                <span className="source-dot" data-source={r.source} />
                <strong>{r.provider}{r.accountID !== r.provider ? ` · ${r.accountLabel ?? "Account"}` : ""}</strong>
                <span className="source-name">{r.source}</span>
                <span className="source-ms">{r.quota ? `${Math.round(r.elapsedMs)} ms` : "—"}</span>
                <span className="source-note">{r.note ?? (r.quota ? "OK" : "No data")}</span>
              </div>
            ))}
          </div>
        </section>
      )}
    </div>
  );
}

function AccountCard({ quota, nowMs, settings }: { quota: ProviderQuota; nowMs: number; settings: WidgetDisplaySettings }) {
  const schedule = settings.paceSchedule;
  const sessionLeft = quota.session.leftPercent;
  const sessionTarget = effectiveTimeLeftPercent(quota.session, nowMs, schedule);
  const sessionDelta = Math.round(sessionLeft - sessionTarget);
  const sessionStatus = statusForDelta(sessionDelta);
  const sessionColor = colorFor(sessionStatus, quota.provider, settings);
  const sessionDisplay = displayedPercent(quota.session, settings.showUsedPercent);

  const weeklyLeft = quota.weekly.leftPercent;
  const weeklyTarget = effectiveTimeLeftPercent(quota.weekly, nowMs, schedule);
  const weeklyDelta = Math.round(weeklyLeft - weeklyTarget);
  const weeklyStatus = statusForDelta(weeklyDelta);
  const weeklyColor = colorFor(weeklyStatus, quota.provider, settings);
  const weeklyDisplay = displayedPercent(quota.weekly, settings.showUsedPercent);

  return (
    <article className="account-card">
      <div className="account-card-head">
        <div className="account-identity">
          <ProviderIcon provider={quota.provider} size={18} />
          <div>
            <strong>{quotaDisplayTitle(quota)}</strong>
            <small>Updated {formatRelativeTime(quota.updatedAt, nowMs)}</small>
          </div>
        </div>
        <span className={`pace-pill pace-${sessionStatus}`}>{paceBadgeLong(quota.session, nowMs, schedule)}</span>
      </div>

      <div className="account-metrics">
        {[
          { w: quota.session, color: sessionColor, status: sessionStatus, display: sessionDisplay, left: sessionLeft, target: sessionTarget, delta: sessionDelta },
          { w: quota.weekly, color: weeklyColor, status: weeklyStatus, display: weeklyDisplay, left: weeklyLeft, target: weeklyTarget, delta: weeklyDelta },
        ].map(({ w, color, status, display, target, delta }) => (
          <div className="metric-block" key={w.label}>
            <div className="metric-top">
              <span>{w.label === "Session" ? "5h session" : w.label === "Weekly" ? "7d weekly" : `${w.shortWindow} ${w.label}`}</span>
              <small>{settings.showUsedPercent ? "used" : "left"}</small>
            </div>
            <div className="metric-value-row">
              <strong style={{ color }}>{Math.round(display)}%</strong>
              <span className={`metric-delta status-${status}`}>
                {delta > 0 ? `+${delta}% reserve` : delta < 0 ? `${delta}% deficit` : "on pace"}
              </span>
            </div>
            <div className="mini-bar">
              <div className="mini-bar-fill" style={{ width: `${display}%`, background: color }} />
              <div className="mini-bar-tick" style={{ left: `${settings.showUsedPercent ? 100 - target : target}%` }} />
            </div>
            <div className="metric-meta">
              <span>{formattedReset(w, nowMs, settings)}</span>
              <span>{forecastSummary(w, nowMs, schedule, true)}</span>
            </div>
          </div>
        ))}
      </div>
    </article>
  );
}

function colorFor(status: ReturnType<typeof statusForDelta>, provider: TrackedProvider, settings: WidgetDisplaySettings): string {
  switch (settings.colorTheme) {
    case "OpenAI Mono":
      return "var(--ink)";
    case "Provider Brand":
      return providerAccent(settings, provider);
    case "Classic":
      return status === "good" ? "var(--good)" : status === "pace" ? "var(--pace)" : "var(--hot)";
    default:
      return status === "good" ? "var(--good)" : status === "pace" ? "var(--pace)" : "var(--hot)";
  }
}

// MARK: - Widgets

function WidgetsPage({
  snapshot,
  quotas,
  accountQuotas,
  effectiveAccount,
  accounts,
  nowMs,
  isDemo,
  layout,
  setLayout,
  selectedAccount,
  setSelectedAccount,
  settings,
  updateSettings,
  showToast,
}: {
  snapshot: PaceSnapshot;
  quotas: ProviderQuota[];
  accountQuotas: ProviderQuota[];
  effectiveAccount: ProviderAccount | undefined;
  accounts: ProviderAccount[];
  nowMs: number;
  isDemo: boolean;
  layout: WidgetLayout;
  setLayout: (l: WidgetLayout) => void;
  selectedAccount: string;
  setSelectedAccount: (id: string) => void;
  settings: WidgetDisplaySettings;
  updateSettings: (fn: (s: WidgetDisplaySettings) => WidgetDisplaySettings) => void;
  showToast: (msg: string) => void;
}) {
  const [previewTheme, setPreviewTheme] = useState<"dark" | "light">("dark");
  const activeMeta = WIDGET_LAYOUTS.find((w) => w.id === layout)!;
  const singleQuotas = effectiveAccount ? quotas.filter((q) => q.accountID === effectiveAccount.id) : [];
  const previewQuotas = activeMeta.scope === "multi" ? quotas : singleQuotas.length > 0 ? singleQuotas : accountQuotas;
  const providerChoices = accounts.filter((a) => quotas.some((q) => q.accountID === a.id) || accounts.length === 1);
  const choices = providerChoices.length > 0 ? providerChoices : accounts;

  const openFloating = async () => {
    if (!isDesktop()) {
      showToast("Floating widget windows are available in the desktop app");
      return;
    }
    try {
      await tauriInvoke("open_widget_window", { layout, accountId: effectiveAccount?.id ?? null });
      showToast("Opened floating widget window");
    } catch {
      showToast("Could not open widget window");
    }
  };

  return (
    <div className="stack-lg">
      <section className="widget-lab-layout">
        <div className="widget-preview-col">
          <div className="preview-toolbar">
            <div className="row gap-sm wrap">
              <label className="select-field">
                <span>Account</span>
                <select value={effectiveAccount?.id ?? ""} onChange={(e) => setSelectedAccount((e.target as HTMLSelectElement).value)}>
                  {choices.map((a) => (
                    <option key={a.id} value={a.id}>
                      {isDefaultAccount(a) ? PROVIDERS[a.provider].displayName : `${PROVIDERS[a.provider].displayName} · ${a.label || "Account"}`}
                    </option>
                  ))}
                </select>
              </label>
            </div>
            <div className="row gap-sm">
              <Segmented
                ariaLabel="Preview theme"
                options={[{ value: "dark", label: "Dark" }, { value: "light", label: "Light" }]}
                value={previewTheme}
                onChange={setPreviewTheme}
              />
              <button type="button" className="btn subtle" onClick={() => void openFloating}>
                Pin floating widget
              </button>
            </div>
          </div>
          <div className="preview-stage" data-theme={previewTheme}>
            <div className="preview-backdrop">
              <WidgetRenderer
                layout={layout}
                quotas={previewQuotas}
                nowMs={nowMs}
                settings={settings}
                accountID={effectiveAccount?.id}
                demo={isDemo}
              />
            </div>
            <div className="preview-caption">
              <strong>{activeMeta.name}</strong>
              <span>{activeMeta.size === "large" ? "Large" : "Medium"} · {activeMeta.scope === "multi" ? "All providers" : "Editable account"}</span>
            </div>
          </div>
        </div>

        <div className="widget-control-col">
          <div className="panel">
            <h2>Layout</h2>
            <p class="muted">Pick a widget style. Settings apply live to every preview.</p>
            <div className="layout-grid">
              {WIDGET_LAYOUTS.map((w) => (
                <button
                  key={w.id}
                  type="button"
                  className={`layout-option ${layout === w.id ? "active" : ""}`}
                  onClick={() => setLayout(w.id)}
                >
                  <span className="layout-icon">
                    <LayoutThumb layout={w.id} />
                  </span>
                  <span>
                    <strong>{w.name}</strong>
                    <small>{w.description}</small>
                  </span>
                </button>
              ))}
            </div>
          </div>
          <div className="panel">
            <h2>Quick presets</h2>
            <p class="muted">Curated visibility presets. Provider enablement and custom colors are preserved.</p>
            <div className="preset-row">
              {[
                { id: "raycast", label: "Raycast" },
                { id: "minimal", label: "Minimal" },
                { id: "detailed", label: "Detailed" },
                { id: "openAIMono", label: "OpenAI Mono" },
              ].map((p) => (
                <button
                  key={p.id}
                  type="button"
                  className="btn subtle"
                  onClick={() => updateSettings((cur) => applyPreset(cur, PRESETS[p.id as keyof typeof PRESETS]()))}
                >
                  {p.label}
                </button>
              ))}
            </div>
            <div className="quick-toggles">
              <Toggle checked={settings.showPaceLabels} onChange={(v) => updateSettings((s) => ({ ...s, showPaceLabels: v }))} label="Pace labels" />
              <Toggle checked={settings.showForecastText} onChange={(v) => updateSettings((s) => ({ ...s, showForecastText: v }))} label="Forecast text" />
              <Toggle checked={settings.showResetTime} onChange={(v) => updateSettings((s) => ({ ...s, showResetTime: v }))} label="Reset times" />
              <Toggle checked={settings.showDeficitHatch} onChange={(v) => updateSettings((s) => ({ ...s, showDeficitHatch: v }))} label="Deficit hatch" />
            </div>
            <p className="hint">
              Need every toggle, palette and schedule option? Open <button type="button" className="link" onClick={() => window.dispatchEvent(new CustomEvent("agentpace-navigate", { detail: "settings" }))}>Settings</button>. Pinned windows stay on top and refresh from the shared snapshot.
            </p>
          </div>
        </div>
      </section>

      <section className="section-head">
        <div>
          <h2>All layouts</h2>
          <p>Live previews using the selected account and current display settings.</p>
        </div>
      </section>
      <div className="widget-gallery" data-theme={previewTheme}>
        {WIDGET_LAYOUTS.map((w) => (
          <div className={`gallery-item ${w.size === "large" ? "gallery-large" : ""}`} key={w.id}>
            <div className="gallery-widget">
              <WidgetRenderer
                layout={w.id}
                quotas={w.scope === "multi" ? quotas : previewQuotas}
                nowMs={nowMs}
                settings={settings}
                accountID={effectiveAccount?.id}
                demo={isDemo}
              />
            </div>
            <div className="gallery-caption">
              <strong>{w.name}</strong>
              <span>{w.size === "large" ? "Large" : "Medium"}</span>
            </div>
          </div>
        ))}
      </div>
    </div>
  );
}

function LayoutThumb({ layout }: { layout: WidgetLayout }) {
  switch (layout) {
    case "pace-bars":
      return (
        <svg viewBox="0 0 36 24" width="36" height="24" aria-hidden="true">
          <rect x="3" y="5" width="30" height="4" rx="2" fill="currentColor" opacity=".25" />
          <rect x="3" y="5" width="22" height="4" rx="2" fill="currentColor" />
          <rect x="3" y="15" width="30" height="4" rx="2" fill="currentColor" opacity=".25" />
          <rect x="3" y="15" width="11" height="4" rx="2" fill="currentColor" />
        </svg>
      );
    case "dual-tiles":
      return (
        <svg viewBox="0 0 36 24" width="36" height="24" aria-hidden="true">
          <rect x="3" y="3" width="14" height="18" rx="3" fill="currentColor" opacity=".18" />
          <rect x="19" y="3" width="14" height="18" rx="3" fill="currentColor" opacity=".18" />
          <rect x="5.5" y="6" width="7" height="6" rx="1.5" fill="currentColor" />
          <rect x="21.5" y="6" width="7" height="6" rx="1.5" fill="currentColor" opacity=".55" />
        </svg>
      );
    case "twin-rings":
      return (
        <svg viewBox="0 0 36 24" width="36" height="24" aria-hidden="true">
          <circle cx="10" cy="12" r="7" fill="none" stroke="currentColor" opacity=".25" strokeWidth="3" />
          <circle cx="26" cy="12" r="7" fill="none" stroke="currentColor" opacity=".25" strokeWidth="3" />
          <path d="M10 5a7 7 0 0 1 6.5 9.5" fill="none" stroke="currentColor" strokeWidth="3" strokeLinecap="round" />
          <path d="M26 5a7 7 0 0 1 3 12" fill="none" stroke="currentColor" strokeWidth="3" strokeLinecap="round" />
        </svg>
      );
    case "countdown-timeline":
      return (
        <svg viewBox="0 0 36 24" width="36" height="24" aria-hidden="true">
          <path d="M4 12h28M4 12l4-3M4 12l4 3M32 12l-4-3M32 12l-4 3" stroke="currentColor" strokeWidth="1.6" fill="none" strokeLinecap="round" />
          <circle cx="14" cy="12" r="3" fill="currentColor" />
          <rect x="7" y="5" width="22" height="2.4" rx="1.2" fill="currentColor" opacity=".3" />
        </svg>
      );
    case "compact-stack":
      return (
        <svg viewBox="0 0 36 24" width="36" height="24" aria-hidden="true">
          {[4, 10, 16].map((y) => (
            <g key={y}>
              <rect x="4" y={y} width="4" height="4" rx="1" fill="currentColor" />
              <rect x="11" y={y + 1} width="21" height="2" rx="1" fill="currentColor" opacity=".3" />
              <rect x="11" y={y + 1} width={[15, 8, 12][y / 6 - 0.666]} height="2" rx="1" fill="currentColor" />
            </g>
          ))}
        </svg>
      );
    case "all-in-one":
      return (
        <svg viewBox="0 0 36 24" width="36" height="24" aria-hidden="true">
          <rect x="3" y="3" width="30" height="18" rx="3" fill="currentColor" opacity=".16" />
          <rect x="6" y="6" width="9" height="3" rx="1" fill="currentColor" />
          <rect x="6" y="11" width="24" height="2" rx="1" fill="currentColor" opacity=".55" />
          <rect x="6" y="15" width="24" height="2" rx="1" fill="currentColor" opacity=".55" />
        </svg>
      );
  }
}

// MARK: - Providers

const PROVIDER_HINTS: Record<TrackedProvider, string> = {
  codex: "Desktop reads the official codex app-server JSON-RPC and falls back to ~/.codex/sessions rollout logs.",
  claude: "Desktop reads ~/.config/agentpace/claude-usage.json, ~/.claude/.credentials.json, or the Claude Code keychain item (OAuth opt-in).",
  antigravity: "Desktop runs the official agy usage --json CLI.",
  copilot: "Desktop runs gh auth token and queries the GitHub Copilot quota API.",
  openrouter: "Paste an OpenRouter API key. It is stored in the OS keychain on desktop, or this browser only on web.",
  gemini: "Enter your current usage manually below; values refresh pacing automatically.",
  cursor: "Enter your current usage manually below; values refresh pacing automatically.",
  windsurf: "Enter your current usage manually below; values refresh pacing automatically.",
};

function toLocalInput(ms: number): string {
  const d = new Date(ms);
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

function fromLocalInput(value: string): number | null {
  if (!value) return null;
  const ms = new Date(value).getTime();
  return Number.isFinite(ms) ? ms : null;
}

function ProvidersPage({
  state,
  setState,
  host,
  nowMs,
  doRefresh,
  showToast,
  selectedAccount,
  setSelectedAccount,
}: {
  state: AppState;
  setState: (updater: (prev: AppState | null) => AppState | null) => void;
  host: HostAdapter;
  nowMs: number;
  doRefresh: (override?: AppState, silent?: boolean) => Promise<void>;
  showToast: (msg: string) => void;
  selectedAccount: string;
  setSelectedAccount: (id: string) => void;
}) {
  const [keyDrafts, setKeyDrafts] = useState<Record<string, string>>({});
  const [addDrafts, setAddDrafts] = useState<Record<string, { label: string; configDirectory: string }>>({});
  const [savedKey, setSavedKey] = useState<Record<string, boolean>>({});

  const updateUsage = (accountID: string, patch: Partial<InAppUsageEntry>) => {
    setState((prev) => {
      if (!prev) return prev;
      const existing = prev.inAppUsage[accountID];
      const base: InAppUsageEntry =
        existing ?? {
          sessionLeft: 100,
          sessionResetsAt: nowMs + 5 * 3600_000,
          weeklyLeft: 100,
          weeklyResetsAt: nowMs + 7 * 86400_000,
          updatedAt: nowMs,
        };
      const next: InAppUsageEntry = { ...base, ...patch, updatedAt: nowMs };
      return { ...prev, inAppUsage: { ...prev.inAppUsage, [accountID]: next } };
    });
  };

  const clearUsage = (accountID: string) => {
    setState((prev) => {
      if (!prev) return prev;
      const copy = { ...prev.inAppUsage };
      delete copy[accountID];
      return { ...prev, inAppUsage: copy };
    });
  };

  const handleAddAccount = (provider: TrackedProvider) => {
    const draft = addDrafts[provider] ?? { label: "", configDirectory: "" };
    if (!draft.label.trim()) {
      showToast("Give the new account a label first");
      return;
    }
    setState((prev) => {
      if (!prev) return prev;
      const added = addAccount(prev.accounts, provider, draft.label.trim(), draft.configDirectory.trim() || undefined);
      if (!added) {
        showToast(`Up to 8 accounts per provider`);
        return prev;
      }
      setSelectedAccount(added.account.id);
      return { ...prev, accounts: added.accounts };
    });
    setAddDrafts((d) => ({ ...d, [provider]: { label: "", configDirectory: "" } }));
  };

  const handleSaveKey = async (account: ProviderAccount) => {
    const draft = keyDrafts[account.id]?.trim();
    if (!draft) {
      showToast("Paste an OpenRouter API key first");
      return;
    }
    await host.setSecret(openRouterSecretKey(account.id), draft);
    setKeyDrafts((d) => ({ ...d, [account.id]: "" }));
    setSavedKey((s) => ({ ...s, [account.id]: true }));
    showToast("OpenRouter key saved");
    await doRefresh();
  };

  const handleRemoveKey = async (account: ProviderAccount) => {
    await host.deleteSecret(openRouterSecretKey(account.id));
    setSavedKey((s) => ({ ...s, [account.id]: false }));
    showToast("OpenRouter key removed");
    await doRefresh();
  };

  return (
    <div className="stack-lg">
      <div className="banner subtle">
        <div>
          <strong>{isDesktop() ? "Desktop host active" : "Browser/PWA host active"}</strong>
          <p>
            {isDesktop()
              ? "Local CLIs, credential files, OS keychain, and direct HTTPS fetch are available. Manual usage works everywhere."
              : "Browsers cannot run CLIs, read local files, or unlock the OS keychain. Use manual usage entry, OpenRouter keys, or import a snapshot."}
          </p>
        </div>
        <button type="button" className="btn primary" onClick={() => void doRefresh()}>Refresh all</button>
      </div>

      <div className="provider-list">
        {TRACKED_PROVIDERS.map((provider) => {
          const accounts = state.accounts.filter((a) => a.provider === provider);
          const enabled = isProviderEnabled(state.settings, provider);
          const meta = PROVIDERS[provider];
          const results = state.lastResults.filter((r) => r.provider === provider);
          const lastResult = results.find((r) => r.quota) ?? results[0];
          return (
            <section className={`provider-card ${enabled ? "" : "provider-disabled"}`} key={provider}>
              <div className="provider-head">
                <div className="account-identity">
                  <ProviderIcon provider={provider} size={20} />
                  <div>
                    <strong>{meta.displayName}</strong>
                    <small>{lastResult ? `${lastResult.source}${lastResult.note ? ` · ${lastResult.note}` : ""}` : "Not fetched yet"}</small>
                  </div>
                </div>
                <div className="row gap-sm">
                  <button type="button" className="link small" onClick={() => window.open(meta.usageDashboardURL, "_blank", "noopener")}>
                    Usage dashboard ↗
                  </button>
                  <Toggle
                    checked={enabled}
                    onChange={(v) => setState((prev) => (prev ? { ...prev, settings: setProviderEnabled(prev.settings, provider, v) } : prev))}
                    label={enabled ? "Visible" : "Hidden"}
                  />
                </div>
              </div>
              <p className="provider-hint">{PROVIDER_HINTS[provider]}</p>
              {provider === "claude" && (
                <div className="provider-option">
                  <Toggle
                    checked={state.allowClaudeOAuth}
                    onChange={(v) => {
                      setState((prev) => (prev ? { ...prev, allowClaudeOAuth: v } : prev));
                      showToast(v ? "Claude OAuth API enabled — refresh to fetch" : "Claude OAuth API disabled");
                    }}
                    label="Claude OAuth usage API"
                    description="Off by default. When enabled, AgentPace reads ~/.claude/.credentials.json (or the macOS Keychain item) and calls Anthropic's usage endpoint. Local statusline cache still works without this."
                  />
                </div>
              )}

              <div className="account-list">
                {accounts.map((account) => {
                  const usage = state.inAppUsage[account.id];
                  const result = state.lastResults.find((r) => r.accountID === account.id);
                  const sessionReset = usage ? (typeof usage.sessionResetsAt === "number" ? usage.sessionResetsAt : fromLocalInput(String(usage.sessionResetsAt)) ?? nowMs + 5 * 3600_000) : nowMs + 5 * 3600_000;
                  const weeklyReset = usage ? (typeof usage.weeklyResetsAt === "number" ? usage.weeklyResetsAt : fromLocalInput(String(usage.weeklyResetsAt)) ?? nowMs + 7 * 86400_000) : nowMs + 7 * 86400_000;
                  const selected = account.id === selectedAccount;
                  return (
                    <div className={`account-row ${selected ? "selected" : ""}`} key={account.id}>
                      <div className="account-row-head">
                        <div className="row gap-sm wrap">
                          <button type="button" className="link" onClick={() => setSelectedAccount(account.id)}>
                            {isDefaultAccount(account) ? `${meta.displayName} (primary)` : account.label || "Account"}
                          </button>
                          {account.configDirectory && <code className="chip">{account.configDirectory}</code>}
                          <span className="chip">{result ? result.source : usage ? "Manual entry" : "No source"}</span>
                        </div>
                        {!isDefaultAccount(account) && (
                          <button
                            type="button"
                            className="btn danger small"
                            onClick={() => setState((prev) => (prev ? { ...prev, accounts: removeAccount(prev.accounts, account.id) } : prev))}
                          >
                            Remove
                          </button>
                        )}
                      </div>

                      {provider === "openrouter" && (
                        <div className="secret-row">
                          <input
                            type="password"
                            placeholder="sk-or-v1-…"
                            autocomplete="off"
                            value={keyDrafts[account.id] ?? ""}
                            onInput={(e) => setKeyDrafts((d) => ({ ...d, [account.id]: (e.target as HTMLInputElement).value }))}
                          />
                          <button type="button" className="btn primary small" onClick={() => void handleSaveKey(account)}>Save key</button>
                          <button type="button" className="btn subtle small" onClick={() => void handleRemoveKey(account)}>Remove</button>
                          {savedKey[account.id] && <span className="chip success">Stored in keychain/browser</span>}
                        </div>
                      )}

                      <details className="usage-editor" open={!!usage}>
                        <summary>
                          <span>
                            {usage
                              ? `Manual usage — ${Math.round(usage.sessionLeft)}% session · ${Math.round(usage.weeklyLeft)}% weekly`
                              : "Manual usage — not set"}
                          </span>
                          {usage && (
                            <button
                              type="button"
                              className="btn subtle small"
                              onClick={(e) => {
                                e.preventDefault();
                                clearUsage(account.id);
                              }}
                            >
                              Clear
                            </button>
                          )}
                        </summary>
                        <div className="usage-grid">
                          <SliderField
                            label="Session remaining"
                            value={usage?.sessionLeft ?? 100}
                            onChange={(v) => updateUsage(account.id, { sessionLeft: v })}
                          />
                          <label className="field-inline">
                            <span>Session resets</span>
                            <input
                              type="datetime-local"
                              value={toLocalInput(sessionReset)}
                              onInput={(e) => {
                                const ms = fromLocalInput((e.target as HTMLInputElement).value);
                                if (ms != null) updateUsage(account.id, { sessionResetsAt: ms });
                              }}
                            />
                          </label>
                          <SliderField
                            label="Weekly remaining"
                            value={usage?.weeklyLeft ?? 100}
                            onChange={(v) => updateUsage(account.id, { weeklyLeft: v })}
                          />
                          <label className="field-inline">
                            <span>Weekly resets</span>
                            <input
                              type="datetime-local"
                              value={toLocalInput(weeklyReset)}
                              onInput={(e) => {
                                const ms = fromLocalInput((e.target as HTMLInputElement).value);
                                if (ms != null) updateUsage(account.id, { weeklyResetsAt: ms });
                              }}
                            />
                          </label>
                        </div>
                        <p className="hint">Manual entries are stored locally (zero account data). Use them for Gemini, Cursor, Windsurf, or any provider without a desktop source.</p>
                      </details>
                    </div>
                  );
                })}
              </div>

              <div className="add-account-row">
                <input
                  type="text"
                  placeholder="New account label"
                  maxLength={32}
                  value={addDrafts[provider]?.label ?? ""}
                  onInput={(e) => {
                    const label = (e.target as HTMLInputElement).value;
                    setAddDrafts((d) => ({ ...d, [provider]: { label, configDirectory: d[provider]?.configDirectory ?? "" } }));
                  }}
                />
                {(provider === "codex" || provider === "claude" || provider === "copilot") && (
                  <input
                    type="text"
                    placeholder="Optional config directory (~/.codex-work)"
                    value={addDrafts[provider]?.configDirectory ?? ""}
                    onInput={(e) => {
                      const configDirectory = (e.target as HTMLInputElement).value;
                      setAddDrafts((d) => ({ ...d, [provider]: { label: d[provider]?.label ?? "", configDirectory } }));
                    }}
                  />
                )}
                <button type="button" className="btn subtle small" onClick={() => handleAddAccount(provider)}>
                  Add account
                </button>
              </div>
            </section>
          );
        })}
      </div>
    </div>
  );
}

// MARK: - Pacing Lab

function PacingLabPage({ settings }: { settings: WidgetDisplaySettings }) {
  const [sessionLeft, setSessionLeft] = useState(72);
  const [sessionElapsed, setSessionElapsed] = useState(42);
  const [weeklyLeft, setWeeklyLeft] = useState(48);
  const [weeklyElapsed, setWeeklyElapsed] = useState(64);
  const nowMs = Date.now();

  const quota: ProviderQuota = useMemo(() => {
    const session = makeWindow({
      label: "Session",
      shortWindow: "5h",
      windowMinutes: 300,
      leftPercent: sessionLeft,
      resetsAt: nowMs + ((100 - sessionElapsed) / 100) * 300 * 60_000,
      nowMs,
    });
    const weekly = makeWindow({
      label: "Weekly",
      shortWindow: "7d",
      windowMinutes: 10080,
      leftPercent: weeklyLeft,
      resetsAt: nowMs + ((100 - weeklyElapsed) / 100) * 10080 * 60_000,
      nowMs,
    });
    return {
      provider: "codex",
      accountID: "codex",
      accountLabel: null,
      session,
      weekly,
      updatedAt: nowMs,
    };
  }, [sessionLeft, sessionElapsed, weeklyLeft, weeklyElapsed]);

  const labSettings: WidgetDisplaySettings = {
    ...settings,
    showHeaderTitle: true,
    showProviderNames: true,
    showPaceLabels: true,
    showForecastText: true,
    showDeficitHatch: true,
    showWarningMarkers: true,
    showWorkdayTicks: true,
  };

  const snap: PaceSnapshot = {
    generatedAt: nowMs,
    providers: { codex: quota },
    isLiveData: false,
    settings: labSettings,
  };

  return (
    <div className="lab-grid">
      <section className="panel lab-controls">
        <h2>What-if controls</h2>
        <p class="muted">Move remaining quota and elapsed window time to explore pace, deficits and depletion forecasts.</p>
        <div className="lab-group">
          <h3>Session · 5 hours</h3>
          <SliderField label="Remaining quota" value={sessionLeft} onChange={setSessionLeft} />
          <SliderField label="Window elapsed" value={sessionElapsed} onChange={setSessionElapsed} />
        </div>
        <div className="lab-group">
          <h3>Weekly · 7 days</h3>
          <SliderField label="Remaining quota" value={weeklyLeft} onChange={setWeeklyLeft} />
          <SliderField label="Window elapsed" value={weeklyElapsed} onChange={setWeeklyElapsed} />
        </div>
        <div className="lab-readout">
          {[quota.session, quota.weekly].map((w) => {
            const target = effectiveTimeLeftPercent(w, nowMs, labSettings.paceSchedule);
            const delta = Math.round(w.leftPercent - target);
            const status = statusForDelta(delta);
            const color = colorFor(status, "codex", labSettings);
            return (
              <div className="lab-readout-row" key={w.label}>
                <span>{w.label}</span>
                <strong style={{ color }}>{Math.round(w.leftPercent)}% left</strong>
                <span>target {Math.round(target)}% · {paceBadgeLong(w, nowMs, labSettings.paceSchedule)}</span>
                <small>{forecastSummary(w, nowMs, labSettings.paceSchedule, false)}</small>
              </div>
            );
          })}
        </div>
      </section>
      <section className="lab-preview">
        <div className="preview-stage" data-theme="dark">
          <div className="preview-backdrop">
            <WidgetRenderer layout="pace-bars" quotas={[quota]} nowMs={nowMs} settings={labSettings} demo />
          </div>
        </div>
        <div className="preview-stage" data-theme="light">
          <div className="preview-backdrop">
            <WidgetRenderer layout="dual-tiles" quotas={[quota]} nowMs={nowMs} settings={labSettings} demo />
          </div>
        </div>
        <div className="preview-stage" data-theme="dark">
          <div className="preview-backdrop">
            <WidgetRenderer layout="twin-rings" quotas={[quota]} nowMs={nowMs} settings={labSettings} demo />
          </div>
        </div>
        <div className="preview-stage" data-theme="light">
          <div className="preview-backdrop">
            <WidgetRenderer layout="countdown-timeline" quotas={[quota]} nowMs={nowMs} settings={labSettings} demo />
          </div>
        </div>
        <div className="preview-stage" data-theme="dark">
          <div className="preview-backdrop">
            <WidgetRenderer layout="all-in-one" quotas={[quota]} nowMs={nowMs} settings={labSettings} demo />
          </div>
        </div>
      </section>
    </div>
  );
}

// MARK: - Settings

function SettingsPage({
  settings,
  updateSettings,
  showToast,
}: {
  settings: WidgetDisplaySettings;
  updateSettings: (fn: (s: WidgetDisplaySettings) => WidgetDisplaySettings) => void;
  showToast: (msg: string) => void;
}) {
  const set = <K extends keyof WidgetDisplaySettings>(key: K, value: WidgetDisplaySettings[K]) => {
    updateSettings((s) => ({ ...s, [key]: value }));
  };

  const boolGroups: { title: string; description: string; items: { key: keyof WidgetDisplaySettings; label: string; description: string }[] }[] = [
    {
      title: "Text & labels",
      description: "Control exactly what each widget prints.",
      items: [
        { key: "showHeaderTitle", label: "Header title", description: "AgentPace product title" },
        { key: "showHeaderSubtitle", label: "Header subtitle", description: "Small status caption" },
        { key: "showColumnHeaders", label: "Section headers", description: "Window / pace / reset columns" },
        { key: "showWindowDurations", label: "Window durations", description: "Show 5h / 7d beside labels" },
        { key: "showProviderNames", label: "Provider names", description: "Show provider and account title" },
        { key: "showPercentageText", label: "Percentage numbers", description: "Hero remaining or used %" },
        { key: "showResetTime", label: "Reset times", description: "Countdown and clock" },
        { key: "showPaceLabels", label: "Pace pills", description: "Under / on / over pace badge" },
        { key: "showForecastText", label: "Forecast text", description: "Reserve, deficit and depletion" },
      ],
    },
    {
      title: "Visual elements",
      description: "Bars, ticks, hatching and icon styling.",
      items: [
        { key: "showProviderIcons", label: "Provider icons", description: "Glyph beside provider name" },
        { key: "showPaceTick", label: "Even-pace tick", description: "Vertical tick or ring dot" },
        { key: "showDeficitHatch", label: "Deficit hatch", description: "Hatched strip showing the gap" },
        { key: "showWorkdayTicks", label: "Weekly workday ticks", description: "Day / workday boundaries on weekly bars" },
        { key: "showWarningMarkers", label: "Warning markers", description: "Threshold markers on quota bars" },
        { key: "useSculptedIconNotch", label: "Sculpted icon notch", description: "Compact top-left icon indent" },
      ],
    },
  ];

  const thresholdUpdate = (key: keyof WidgetDisplaySettings["warningThresholds"], value: number) => {
    updateSettings((s) => ({
      ...s,
      warningThresholds: { ...s.warningThresholds, [key]: Math.max(1, Math.min(99, Math.round(value || 1))) },
    }));
  };

  return (
    <div className="stack-lg">
      <section className="panel">
        <div className="panel-head">
          <div>
            <h2>Presets</h2>
            <p>One-click curated configurations. Provider visibility, custom colors and schedule are preserved.</p>
          </div>
          <button type="button" className="btn subtle" onClick={() => updateSettings(() => defaultSettings())}>
            Reset all settings
          </button>
        </div>
        <div className="preset-cards">
          {[
            { id: "raycast", name: "Raycast", desc: "Default surgical bars and clean numbers." },
            { id: "minimal", name: "Minimal", desc: "Provider names and subtle 5h/7d headers." },
            { id: "detailed", name: "Detailed", desc: "Every label, hatch, forecast and tick." },
            { id: "openAIMono", name: "OpenAI Mono", desc: "Monochrome ink numerals and pill tracks." },
          ].map((p) => (
            <button
              key={p.id}
              type="button"
              className="preset-card"
              onClick={() => {
                updateSettings((cur) => applyPreset(cur, PRESETS[p.id as keyof typeof PRESETS]()));
                showToast(`${p.name} preset applied`);
              }}
            >
              <strong>{p.name}</strong>
              <span>{p.desc}</span>
            </button>
          ))}
        </div>
      </section>

      {boolGroups.map((group) => (
        <section className="panel" key={group.title}>
          <div className="panel-head">
            <div>
              <h2>{group.title}</h2>
              <p>{group.description}</p>
            </div>
          </div>
          <div className="toggle-grid">
            {group.items.map((item) => (
              <Toggle
                key={item.key}
                label={item.label}
                description={item.description}
                checked={Boolean(settings[item.key])}
                onChange={(v) => set(item.key, v as WidgetDisplaySettings[typeof item.key])}
              />
            ))}
          </div>
        </section>
      ))}

      <section className="panel">
        <div className="panel-head">
          <div>
            <h2>Format, schedule & palette</h2>
            <p>Numbers, clock style, pacing schedule and color system.</p>
          </div>
        </div>
        <div className="form-grid">
          <label className="select-field">
            <span>Color palette</span>
            <select value={settings.colorTheme} onChange={(e) => set("colorTheme", (e.target as HTMLSelectElement).value as WidgetDisplaySettings["colorTheme"])}>
              <option value="Raycast">Raycast</option>
              <option value="OpenAI Mono">OpenAI Mono</option>
              <option value="Provider Brand">Provider Brand</option>
              <option value="Classic">Classic</option>
            </select>
          </label>
          <label className="select-field">
            <span>Reset format</span>
            <select value={settings.resetTimeStyle} onChange={(e) => set("resetTimeStyle", (e.target as HTMLSelectElement).value as WidgetDisplaySettings["resetTimeStyle"])}>
              <option value="Countdown + Clock">Countdown + Clock</option>
              <option value="Countdown Only">Countdown Only</option>
              <option value="Clock Only">Clock Only</option>
            </select>
          </label>
          <label className="select-field">
            <span>Window label style</span>
            <select value={settings.windowLabelStyle} onChange={(e) => set("windowLabelStyle", (e.target as HTMLSelectElement).value as WidgetDisplaySettings["windowLabelStyle"])}>
              <option value="5H / 7D">5H / 7D</option>
              <option value="Icon + 5h/7d">Icon + 5h/7d</option>
              <option value="Pure Icons">Pure Icons</option>
              <option value="Whisper (session)">Whisper (session)</option>
              <option value="Standard (Session)">Standard (Session)</option>
              <option value="Hidden">Hidden</option>
            </select>
          </label>
          <div className="field-stack">
            <span>Weekly pacing schedule</span>
            <Segmented
              options={[
                { value: "7 Calendar Days", label: "7 calendar days" },
                { value: "5 Workdays (Mon-Fri)", label: "5 workdays" },
              ]}
              value={settings.paceSchedule}
              onChange={(v) => set("paceSchedule", v)}
            />
          </div>
          <div className="field-stack">
            <span>Percent mode</span>
            <Segmented
              options={[
                { value: "remaining", label: "Remaining %" },
                { value: "used", label: "Used %" },
              ]}
              value={settings.showUsedPercent ? "used" : "remaining"}
              onChange={(v) => set("showUsedPercent", v === "used")}
            />
          </div>
          <Toggle
            label="24-hour clock"
            description="Use 24h instead of am/pm reset clocks"
            checked={settings.use24HourClock}
            onChange={(v) => set("use24HourClock", v)}
          />
        </div>
      </section>

      <section className="panel">
        <div className="panel-head">
          <div>
            <h2>Warning thresholds</h2>
            <p>Remaining-percent levels for warning and critical markers.</p>
          </div>
        </div>
        <div className="threshold-grid">
          {(
            [
              ["sessionWarning", "Session warning"],
              ["sessionCritical", "Session critical"],
              ["weeklyWarning", "Weekly warning"],
              ["weeklyCritical", "Weekly critical"],
            ] as const
          ).map(([key, label]) => (
            <label className="number-field" key={key}>
              <span>{label}</span>
              <input
                type="number"
                min={1}
                max={99}
                value={settings.warningThresholds[key]}
                onInput={(e) => thresholdUpdate(key, Number((e.target as HTMLInputElement).value))}
              />
            </label>
          ))}
        </div>
        <p className="hint">
          Current effective thresholds: session warning {settings.warningThresholds.sessionWarning}% / critical{" "}
          {settings.warningThresholds.sessionCritical}% · weekly warning {settings.warningThresholds.weeklyWarning}% / critical{" "}
          {effectiveThresholds(settings, "codex")?.weeklyCritical ?? settings.warningThresholds.weeklyCritical}%.
        </p>
      </section>
    </div>
  );
}

// MARK: - Sync

function SyncPage({
  snapshot,
  isDemo,
  nowMs,
  setState,
  showToast,
  host,
}: {
  snapshot: PaceSnapshot;
  isDemo: boolean;
  nowMs: number;
  setState: (updater: (prev: AppState | null) => AppState | null) => void;
  showToast: (msg: string) => void;
  host: HostAdapter;
}) {
  const [importText, setImportText] = useState("");
  const [error, setError] = useState<string | null>(null);

  const exportJson = useMemo(() => {
    if (isDemo) return "";
    try {
      return JSON.stringify(encodeNormalized(snapshot, nowMs), null, 2);
    } catch {
      return "";
    }
  }, [snapshot, isDemo, nowMs]);

  const copyExport = async () => {
    if (!exportJson) return;
    try {
      await navigator.clipboard.writeText(exportJson);
      showToast("Snapshot JSON copied");
    } catch {
      showToast("Copy failed — select and copy manually");
    }
  };

  const downloadExport = () => {
    if (!exportJson) return;
    const blob = new Blob([exportJson], { type: "application/json" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = "agentpace-snapshot.json";
    a.click();
    URL.revokeObjectURL(url);
    showToast("Snapshot downloaded");
  };

  const handleImport = (text: string) => {
    setError(null);
    const parsed = decodeNormalized(text, Date.now());
    if (!parsed) {
      setError("Unrecognized or malformed AgentPace snapshot JSON.");
      return;
    }
    const quotas = Object.values(parsed.providers);
    setState((prev) => (prev ? { ...prev, settings: parsed.settings, lastQuotas: quotas, lastGeneratedAt: parsed.generatedAt, lastResults: [] } : prev));
    showToast(`Imported ${quotas.length} account${quotas.length === 1 ? "" : "s"}`);
    setImportText("");
  };

  const handleFile = (file: File | null) => {
    if (!file) return;
    if (file.size > 1_048_576) {
      setError("Snapshot file is too large (1 MB max).");
      return;
    }
    const reader = new FileReader();
    reader.onload = () => handleImport(String(reader.result ?? ""));
    reader.onerror = () => setError("Could not read that file.");
    reader.readAsText(file);
  };

  return (
    <div className="sync-grid">
      <section className="panel">
        <div className="panel-head">
          <div>
            <h2>Export snapshot</h2>
            <p>Zero-PII normalized JSON — compatible with the macOS, iPhone and desktop widgets.</p>
          </div>
        </div>
        {isDemo ? (
          <div className="banner subtle">
            <p>Connect a provider or import live data to export a snapshot. Demo data is never exported.</p>
          </div>
        ) : (
          <>
            <div className="row gap-sm wrap">
              <button type="button" className="btn primary" onClick={() => void copyExport()}>Copy JSON</button>
              <button type="button" className="btn subtle" onClick={downloadExport}>Download</button>
            </div>
            <pre className="json-preview" tabIndex={0}>{exportJson}</pre>
          </>
        )}
      </section>

      <section className="panel">
        <div className="panel-head">
          <div>
            <h2>Import snapshot</h2>
            <p>Paste normalized snapshot JSON or choose a file. Invalid or atomic-unsafe data is rejected.</p>
          </div>
        </div>
        <div className="row gap-sm wrap">
          <input
            type="file"
            accept="application/json,.json"
            onChange={(e) => handleFile((e.target as HTMLInputElement).files?.[0] ?? null)}
          />
        </div>
        <textarea
          className="import-area"
          placeholder='{"schemaVersion":1,"generatedAtEpoch":…,"providers":[…]}'
          value={importText}
          onInput={(e) => setImportText((e.target as HTMLTextAreaElement).value)}
        />
        {error && <p className="error-text">{error}</p>}
        <button type="button" className="btn primary" disabled={!importText.trim()} onClick={() => handleImport(importText)}>
          Import snapshot
        </button>
        <p className="hint">
          The normalized format only stores percentages, window minutes and reset timestamps — no tokens, emails or account IDs.
        </p>
      </section>
    </div>
  );
}

// MARK: - Tray popover & floating widget window

export function TrayPopover() {
  const [state, setState] = useState<AppState | null>(null);
  const [nowMs, setNowMs] = useState(() => Date.now());
  const hostRef = useRef<HostAdapter | null>(null);
  if (!hostRef.current) hostRef.current = createHost();
  const host = hostRef.current;

  const reload = useCallback(async () => {
    const s = await loadAppState(host);
    setState(s);
    applyTheme(s.theme);
  }, [host]);

  useEffect(() => {
    void reload();
    const poll = window.setInterval(() => {
      void reload();
      setNowMs(Date.now());
    }, 3000);
    return () => window.clearInterval(poll);
  }, [reload]);

  const refresh = async () => {
    if (!state) return;
    const now = Date.now();
    const { results, quotas } = await fetchAllAccounts({
      accounts: state.accounts,
      host,
      preferences: { allowClaudeKeychainOAuth: state.allowClaudeOAuth === true, credentialUseAllowed: true },
      inAppUsage: state.inAppUsage,
      nowMs: now,
      previous: state.lastQuotas,
    });
    const next: AppState = { ...state, lastQuotas: quotas, lastGeneratedAt: quotas.length ? now : state.lastGeneratedAt, lastResults: results };
    await saveAppState(host, next);
    setState(next);
    window.dispatchEvent(new CustomEvent("agentpace-refresh", { detail: "refresh" }));
  };

  const { snapshot, isDemo } = useSnapshot(state, nowMs);
  const quotas = orderedProviders(snapshot);
  const settings = snapshot.settings;

  return (
    <div className="tray-popover" data-theme={state?.theme ?? "dark"}>
      <div className="tray-head" data-tauri-drag-region>
        <div className="brand compact">
          <span className="brand-mark small"><span>A</span></span>
          <strong>AgentPace</strong>
          {isDemo && <span className="demo-pill small">Demo</span>}
        </div>
        <div className="row gap-xs">
          <button type="button" className="icon-btn" title="Refresh" onClick={() => void refresh()}>↻</button>
          <button
            type="button"
            className="icon-btn"
            title="Open Studio"
            onClick={() => {
              if (isDesktop()) void tauriInvoke("show_main_window");
            }}
          >
            ⤢
          </button>
        </div>
      </div>
      <div className="tray-list">
        {quotas.map((q) => {
          const s = paceDelta(q.session, nowMs, settings.paceSchedule);
          const w = paceDelta(q.weekly, nowMs, settings.paceSchedule);
          const sStatus = statusForDelta(s);
          const wStatus = statusForDelta(w);
          return (
            <div className="tray-row" key={q.accountID}>
              <ProviderIcon provider={q.provider} size={14} />
              <div className="tray-row-main">
                <div className="tray-row-title">
                  <strong>{quotaDisplayTitle(q)}</strong>
                  <span>{formattedReset(q.session, nowMs, settings)}</span>
                </div>
                <div className="tray-bars">
                  {[{ v: q.session, d: s, st: sStatus }, { v: q.weekly, d: w, st: wStatus }].map(({ v, d, st }, i) => (
                    <div className="tray-bar" key={i}>
                      <div className="mini-bar">
                        <div className="mini-bar-fill" style={{ width: `${v.leftPercent}%`, background: colorFor(st, q.provider, settings) }} />
                        <div className="mini-bar-tick" style={{ left: `${effectiveTimeLeftPercent(v, nowMs, settings.paceSchedule)}%` }} />
                      </div>
                      <span>{Math.round(displayedPercent(v, settings.showUsedPercent))}%</span>
                      <em class={`status-${st}`}>{d > 0 ? `+${d}` : d}</em>
                    </div>
                  ))}
                </div>
              </div>
            </div>
          );
        })}
      </div>
      <div className="tray-foot">
        <span>{isDemo ? "Connect a provider in Studio" : `${quotas.length} accounts · updated ${formatRelativeTime(state?.lastGeneratedAt ?? null, nowMs)}`}</span>
        <button type="button" className="link small" onClick={() => { if (isDesktop()) void tauriInvoke("show_main_window"); }}>
          Open Studio
        </button>
      </div>
    </div>
  );
}

export function WidgetWindow() {
  const params = new URLSearchParams(window.location.search);
  const layout = (WIDGET_LAYOUTS.find((w) => w.id === params.get("layout"))?.id ?? "pace-bars") as WidgetLayout;
  const accountId = params.get("account") ?? undefined;
  const [state, setState] = useState<AppState | null>(null);
  const [nowMs, setNowMs] = useState(() => Date.now());
  const theme = (params.get("theme") as "dark" | "light") || "dark";

  useEffect(() => {
    document.body.classList.add("surface-widget");
    document.documentElement.dataset.theme = theme;
    let cancelled = false;
    const load = async () => {
      const raw = await readAppStateRaw();
      if (!raw || cancelled) return;
      try {
        const parsed = JSON.parse(raw) as Partial<AppState>;
        const minimal: AppState = {
          ...defaultAppState(),
          settings: parseSettings(parsed.settings),
          lastQuotas: Array.isArray(parsed.lastQuotas) ? parsed.lastQuotas : [],
          lastGeneratedAt: typeof parsed.lastGeneratedAt === "number" ? parsed.lastGeneratedAt : null,
          theme: parsed.theme === "light" ? "light" : "dark",
        };
        setState(minimal);
      } catch {
        // ignore
      }
    };
    void load();
    const poll = window.setInterval(() => {
      void load();
      setNowMs(Date.now());
    }, 2500);
    return () => {
      cancelled = true;
      window.clearInterval(poll);
    };
  }, [theme]);

  const { snapshot, isDemo } = useSnapshot(state, nowMs);
  const quotas = orderedProviders(snapshot);
  return (
    <div className="widget-window-shell" data-theme={theme}>
      <div
        className="widget-window-drag"
        data-tauri-drag-region
        onDblClick={() => {
          if (isDesktop()) void tauriInvoke("show_main_window");
        }}
      >
        <WidgetRenderer
          layout={layout}
          quotas={quotas}
          nowMs={nowMs}
          settings={snapshot.settings}
          accountID={accountId}
          demo={isDemo}
        />
      </div>
    </div>
  );
}

function parseSettings(raw: unknown): WidgetDisplaySettings {
  return decodeSettings(raw);
}
