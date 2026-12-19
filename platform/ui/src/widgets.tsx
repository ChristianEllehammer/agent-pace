import type { ComponentChildren } from "preact";
import {
  PROVIDERS,
  displayedPercent,
  displayedTargetPercent,
  effectiveTimeLeftPercent,
  effectiveThresholds,
  formattedReset,
  forecastSummary,
  isProviderEnabled,
  isWeeklyWindow,
  paceBadgeLong,
  paceBadgeShort,
  providerAccent,
  quotaAccountBadgeLabel,
  quotaDisplayTitle,
  resetClockString,
  statusForDelta,
  workdayTickFractions,
  type PaceStatus,
  type ProviderQuota,
  type QuotaWindowMetrics,
  type TrackedProvider,
  type WidgetDisplaySettings,
} from "@agentpace/core";
import { ProviderGlyph } from "./icons.tsx";

export type WidgetLayout =
  | "pace-bars"
  | "dual-tiles"
  | "twin-rings"
  | "countdown-timeline"
  | "compact-stack"
  | "all-in-one";

export interface WidgetLayoutMeta {
  id: WidgetLayout;
  name: string;
  size: "medium" | "large";
  scope: "single" | "multi";
  description: string;
}

export const WIDGET_LAYOUTS: readonly WidgetLayoutMeta[] = [
  { id: "pace-bars", name: "Pace-Tick Bars", size: "medium", scope: "single", description: "Cleanest direct replacement with full pace & reset text." },
  { id: "dual-tiles", name: "Dual Split Tiles", size: "medium", scope: "single", description: "Side-by-side oversized Session & Weekly numerals." },
  { id: "twin-rings", name: "Native Twin Rings", size: "medium", scope: "single", description: "Battery-style gauges with pace dot." },
  { id: "countdown-timeline", name: "Countdown Timeline", size: "medium", scope: "single", description: "Plan work around upcoming reset windows." },
  { id: "compact-stack", name: "3-in-1 Compact Stack", size: "medium", scope: "multi", description: "Three providers in one compact card." },
  { id: "all-in-one", name: "All-in-One Overview", size: "large", scope: "multi", description: "Full resets, pace badges & bars for every provider." },
];

interface WindowView {
  window: QuotaWindowMetrics;
  displayPct: number;
  targetPct: number;
  targetLeft: number;
  delta: number;
  status: PaceStatus;
  color: string;
  resetText: string;
  countdown: string;
  clock: string;
  badgeLong: string;
  badgeShort: string;
  forecast: string;
  compactForecast: string;
  weekly: boolean;
}

export function statusColor(
  status: PaceStatus,
  theme: WidgetDisplaySettings["colorTheme"],
  provider: TrackedProvider,
  settings: WidgetDisplaySettings,
): string {
  switch (theme) {
    case "OpenAI Mono":
      return "var(--mono-ink)";
    case "Provider Brand":
      return providerAccent(settings, provider);
    case "Classic":
      return status === "good" ? "var(--good)" : status === "pace" ? "var(--pace)" : "var(--hot)";
    case "Raycast":
    default:
      return status === "good" ? "var(--good)" : status === "pace" ? "var(--pace)" : "var(--hot)";
  }
}

function viewFor(
  window: QuotaWindowMetrics,
  provider: TrackedProvider,
  nowMs: number,
  settings: WidgetDisplaySettings,
): WindowView {
  const schedule = settings.paceSchedule;
  const targetLeft = effectiveTimeLeftPercent(window, nowMs, schedule);
  const delta = Math.round(window.leftPercent - targetLeft);
  const status = statusForDelta(delta);
  const displayPct = displayedPercent(window, settings.showUsedPercent);
  const targetPct = displayedTargetPercent(window, settings.showUsedPercent, schedule, nowMs);
  return {
    window,
    displayPct,
    targetPct,
    targetLeft,
    delta,
    status,
    color: statusColor(status, settings.colorTheme, provider, settings),
    resetText: formattedReset(window, nowMs, settings),
    countdown: countdownText(window, nowMs),
    clock: resetClockString(window, nowMs, settings.use24HourClock),
    badgeLong: paceBadgeLong(window, nowMs, schedule),
    badgeShort: paceBadgeShort(window, nowMs, schedule),
    forecast: forecastSummary(window, nowMs, schedule, false),
    compactForecast: forecastSummary(window, nowMs, schedule, true),
    weekly: isWeeklyWindow(window),
  };
}

function countdownText(window: QuotaWindowMetrics, nowMs: number): string {
  // Kept separate from formattedReset so timeline/countdown views can show compact countdowns.
  const resetMs = window.resetsAt;
  if (resetMs == null) return "--";
  const seconds = (resetMs - nowMs) / 1000;
  if (!Number.isFinite(seconds)) return "--";
  if (seconds <= 30) return "Resetting";
  const totalMin = Math.floor(Math.max(60, seconds) / 60);
  const d = Math.floor(totalMin / 1440);
  const h = Math.floor((totalMin % 1440) / 60);
  const m = totalMin % 60;
  if (d > 0) return `${d}d ${h}h`;
  if (h > 0) return `${h}h ${m}m`;
  return `${Math.max(1, m)}m`;
}

function Bar({
  view,
  settings,
  quota,
  compact = false,
}: {
  view: WindowView;
  settings: WidgetDisplaySettings;
  quota: ProviderQuota;
  compact?: boolean;
}) {
  const w = view.window;
  const thresholds = effectiveThresholds(settings, quota.provider);
  const ticks = settings.showWorkdayTicks ? workdayTickFractions(w, settings.paceSchedule) : [];
  const deficitStart = Math.min(view.displayPct, view.targetPct);
  const deficitWidth = Math.abs(view.targetPct - view.displayPct);
  const showDeficit = settings.showDeficitHatch && view.delta < -3 && deficitWidth > 0.5;
  const warningMarks: number[] = [];
  if (settings.showWarningMarkers && thresholds) {
    const wa = view.weekly ? [thresholds.weeklyWarning, thresholds.weeklyCritical] : [thresholds.sessionWarning, thresholds.sessionCritical];
    for (const pct of wa) {
      const pos = settings.showUsedPercent ? 100 - pct : pct;
      if (pos > 1 && pos < 99) warningMarks.push(pos);
    }
  }
  return (
    <div className={`bar ${compact ? "bar-compact" : ""} ${w.windowMinutes > 7200 ? "bar-weekly" : ""}`} role="img" aria-label={`${w.label} quota`}>
      <div className="bar-track">
        <div className="bar-fill" style={{ width: `${Math.max(0, Math.min(100, view.displayPct))}%`, background: view.color }} />
        {showDeficit && (
          <div
            className="bar-deficit"
            style={{ left: `${deficitStart}%`, width: `${deficitWidth}%` }}
          />
        )}
        {ticks.map((f) => (
          <span key={`wd-${f}`} className="bar-workday-tick" style={{ left: `${f * 100}%` }} />
        ))}
        {warningMarks.map((pos, i) => (
          <span key={`wm-${i}`} className="bar-warning-marker" style={{ left: `${pos}%` }} />
        ))}
        {settings.showPaceTick && (
          <span className="bar-pace-tick" style={{ left: `${Math.max(0, Math.min(100, view.targetPct))}%` }} title="Even-pace target" />
        )}
      </div>
    </div>
  );
}

function WindowGlyphIcon({ weekly }: { weekly: boolean }) {
  return weekly ? (
    <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" aria-hidden="true">
      <rect x="3" y="4.5" width="18" height="16" rx="3" />
      <path d="M3 9.5h18M8 2.5v4M16 2.5v4" />
    </svg>
  ) : (
    <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" aria-hidden="true">
      <circle cx="12" cy="12" r="8.5" />
      <path d="M12 7.5V12l3 2" />
    </svg>
  );
}

function WindowLabel({ window, settings }: { window: QuotaWindowMetrics; settings: WidgetDisplaySettings }) {
  const style = settings.windowLabelStyle;
  if (style === "Hidden") return null;
  if (style === "Pure Icons") return <WindowGlyphIcon weekly={isWeeklyWindow(window)} />;
  if (style === "Icon + 5h/7d") {
    return (
      <span className="label-with-icon">
        <WindowGlyphIcon weekly={isWeeklyWindow(window)} />
        {window.shortWindow}
      </span>
    );
  }
  if (style === "5H / 7D") return <span>{window.shortWindow.toUpperCase()}</span>;
  if (style === "Whisper (session)") return <span>{window.label.toLowerCase()}</span>;
  return <span>{window.label}</span>;
}

function HeaderText({ settings, subtitle }: { settings: WidgetDisplaySettings; subtitle?: string }) {
  if (!settings.showHeaderTitle && !settings.showHeaderSubtitle) return null;
  return (
    <div className="widget-header-text">
      {settings.showHeaderTitle && <strong>AgentPace</strong>}
      {settings.showHeaderSubtitle && <span>{subtitle ?? "Quota pace"}</span>}
    </div>
  );
}

function ProviderTitle({ quota, settings, compact = false }: { quota: ProviderQuota; settings: WidgetDisplaySettings; compact?: boolean }) {
  const badge = quotaAccountBadgeLabel(quota);
  if (!settings.showProviderNames && !settings.showProviderIcons && !badge) return null;
  return (
    <div className={`widget-provider ${compact ? "widget-provider-compact" : ""}`}>
      {settings.showProviderIcons && (
        <span className="widget-provider-glyph" style={{ color: providerAccent(settings, quota.provider) }}>
          <ProviderGlyph provider={quota.provider} size={compact ? 13 : 15} />
        </span>
      )}
      {settings.showProviderNames && <span className="widget-provider-name">{quotaDisplayTitle(quota)}</span>}
      {badge && <span className="widget-account-badge">{badge}</span>}
    </div>
  );
}

function PaceBadge({ view, settings }: { view: WindowView; settings: WidgetDisplaySettings }) {
  if (!settings.showPaceLabels) return null;
  return <span className={`pace-pill pace-${view.status}`}>{view.badgeLong}</span>;
}

function WidgetShell({
  children,
  className = "",
  header,
}: {
  children: ComponentChildren;
  className?: string;
  header?: ComponentChildren;
}) {
  return (
    <div className={`widget-card ${className}`}>
      {header && <div className="widget-topline">{header}</div>}
      {children}
    </div>
  );
}

function singleQuota(quotas: ProviderQuota[], accountID?: string): ProviderQuota | null {
  if (quotas.length === 0) return null;
  if (accountID) {
    const found = quotas.find((q) => q.accountID === accountID);
    if (found) return found;
  }
  return quotas[0];
}

export interface RenderWidgetProps {
  quotas: ProviderQuota[];
  nowMs: number;
  settings: WidgetDisplaySettings;
  accountID?: string;
  demo?: boolean;
}

export function WidgetRenderer({ layout, ...props }: RenderWidgetProps & { layout: WidgetLayout }) {
  const quota = singleQuota(props.quotas, props.accountID);
  switch (layout) {
    case "pace-bars":
      return <PaceBars quota={quota} {...props} />;
    case "dual-tiles":
      return <DualTiles quota={quota} {...props} />;
    case "twin-rings":
      return <TwinRings quota={quota} {...props} />;
    case "countdown-timeline":
      return <CountdownTimeline quota={quota} {...props} />;
    case "compact-stack":
      return <CompactStack {...props} />;
    case "all-in-one":
      return <AllInOne {...props} />;
  }
}

function EmptyWidget() {
  return (
    <WidgetShell className="widget-empty">
      <span>No quota data</span>
      <small>Connect a provider or use demo data.</small>
    </WidgetShell>
  );
}

function PaceBars({ quota, nowMs, settings, demo }: { quota: ProviderQuota | null; nowMs: number; settings: WidgetDisplaySettings; demo?: boolean }) {
  if (!quota) return <EmptyWidget />;
  const session = viewFor(quota.session, quota.provider, nowMs, settings);
  const weekly = viewFor(quota.weekly, quota.provider, nowMs, settings);
  return (
    <WidgetShell className="widget-pace-bars" header={<><ProviderTitle quota={quota} settings={settings} /><HeaderText settings={settings} subtitle={demo ? "Demo preview" : undefined} /></>}>
      {settings.showColumnHeaders && (
        <div className="widget-columns-head">
          <span>Window</span>
          <span>Pace</span>
          <span>Reset</span>
        </div>
      )}
      {[session, weekly].map((view) => (
        <div className={`qb-row status-${view.status}`} key={view.window.label}>
          <div className="qb-row-top">
            <span className="qb-label">
              <WindowLabel window={view.window} settings={settings} />
              {settings.showWindowDurations && settings.windowLabelStyle !== "5H / 7D" && (
                <em>{view.window.shortWindow}</em>
              )}
            </span>
            <span className="qb-numbers">
              {settings.showPercentageText && (
                <strong style={{ color: view.color }}>{Math.round(view.displayPct)}%</strong>
              )}
              <PaceBadge view={view} settings={settings} />
            </span>
          </div>
          <Bar view={view} settings={settings} quota={quota} />
          <div className="qb-row-meta">
            {settings.showResetTime && <span className="qb-reset">{view.resetText}</span>}
            {settings.showForecastText && <span className="qb-forecast">{settings.showPaceLabels ? view.compactForecast : view.badgeLong}</span>}
          </div>
        </div>
      ))}
      {settings.showForecastText && (
        <div className="widget-footnote">
          {settings.showUsedPercent ? "Used" : "Remaining"} · tick marks even pace
        </div>
      )}
    </WidgetShell>
  );
}

function DualTiles({ quota, nowMs, settings, demo }: { quota: ProviderQuota | null; nowMs: number; settings: WidgetDisplaySettings; demo?: boolean }) {
  if (!quota) return <EmptyWidget />;
  const session = viewFor(quota.session, quota.provider, nowMs, settings);
  const weekly = viewFor(quota.weekly, quota.provider, nowMs, settings);
  return (
    <WidgetShell className="widget-dual-tiles" header={<><ProviderTitle quota={quota} settings={settings} /><HeaderText settings={settings} subtitle={demo ? "Demo preview" : undefined} /></>}>
      <div className="tiles-grid">
        {[session, weekly].map((view) => (
          <div className={`tile status-${view.status}`} key={view.window.label}>
            <div className="tile-head">
              <span className="qb-label">
                <WindowLabel window={view.window} settings={settings} />
                {settings.showWindowDurations && settings.windowLabelStyle !== "5H / 7D" && <em>{view.window.shortWindow}</em>}
              </span>
              <PaceBadge view={view} settings={settings} />
            </div>
            <div className="tile-value" style={{ color: view.color }}>
              {settings.showPercentageText ? <>{Math.round(view.displayPct)}<small>%</small></> : <span className="tile-dash">—</span>}
            </div>
            <Bar view={view} settings={settings} quota={quota} />
            <div className="tile-meta">
              {settings.showResetTime && <span className="qb-reset">{view.resetText}</span>}
              {settings.showForecastText && <span>{view.compactForecast}</span>}
            </div>
          </div>
        ))}
      </div>
    </WidgetShell>
  );
}

function TwinRings({ quota, nowMs, settings, demo }: { quota: ProviderQuota | null; nowMs: number; settings: WidgetDisplaySettings; demo?: boolean }) {
  if (!quota) return <EmptyWidget />;
  const session = viewFor(quota.session, quota.provider, nowMs, settings);
  const weekly = viewFor(quota.weekly, quota.provider, nowMs, settings);
  return (
    <WidgetShell className="widget-twin-rings" header={<><ProviderTitle quota={quota} settings={settings} /><HeaderText settings={settings} subtitle={demo ? "Demo preview" : undefined} /></>}>
      <div className="rings-grid">
        {[session, weekly].map((view) => (
          <div className={`ring-cell status-${view.status}`} key={view.window.label}>
            <Ring view={view} settings={settings} />
            <div className="ring-meta">
              <span className="qb-label">
                <WindowLabel window={view.window} settings={settings} />
                {settings.showWindowDurations && settings.windowLabelStyle !== "5H / 7D" && <em>{view.window.shortWindow}</em>}
              </span>
              <PaceBadge view={view} settings={settings} />
              {settings.showResetTime && <span className="qb-reset">{view.countdown} · {view.clock}</span>}
              {settings.showForecastText && <span className="qb-forecast">{view.compactForecast}</span>}
            </div>
          </div>
        ))}
      </div>
    </WidgetShell>
  );
}

function Ring({ view, settings }: { view: WindowView; settings: WidgetDisplaySettings }) {
  const size = 96;
  const stroke = 8;
  const r = (size - stroke) / 2 - 2;
  const c = 2 * Math.PI * r;
  const pct = Math.max(0, Math.min(100, view.displayPct));
  const targetAngle = (Math.max(0, Math.min(100, view.targetPct)) / 100) * 2 * Math.PI - Math.PI / 2;
  const cx = size / 2;
  const cy = size / 2;
  const dotX = cx + r * Math.cos(targetAngle);
  const dotY = cy + r * Math.sin(targetAngle);
  return (
    <div className="ring-wrap" style={{ width: size, height: size }}>
      <svg width={size} height={size} viewBox={`0 0 ${size} ${size}`} aria-hidden="true">
        <circle cx={cx} cy={cy} r={r} fill="none" stroke="var(--widget-track)" strokeWidth={stroke} />
        <circle
          cx={cx}
          cy={cy}
          r={r}
          fill="none"
          stroke={view.color}
          strokeWidth={stroke}
          strokeLinecap="round"
          strokeDasharray={`${(pct / 100) * c} ${c}`}
          transform={`rotate(-90 ${cx} ${cy})`}
        />
        {settings.showPaceTick && (
          <circle cx={dotX} cy={dotY} r={4.4} fill="var(--widget-bg)" stroke={view.color} strokeWidth={2.4} />
        )}
      </svg>
      <div className="ring-center">
        {settings.showPercentageText ? (
          <>
            <strong style={{ color: view.color }}>{Math.round(view.displayPct)}</strong>
            <span>%</span>
          </>
        ) : (
          <span className="tile-dash">—</span>
        )}
      </div>
    </div>
  );
}

function CountdownTimeline({ quota, nowMs, settings, demo }: { quota: ProviderQuota | null; nowMs: number; settings: WidgetDisplaySettings; demo?: boolean }) {
  if (!quota) return <EmptyWidget />;
  const session = viewFor(quota.session, quota.provider, nowMs, settings);
  const weekly = viewFor(quota.weekly, quota.provider, nowMs, settings);
  return (
    <WidgetShell className="widget-countdown" header={<><ProviderTitle quota={quota} settings={settings} /><HeaderText settings={settings} subtitle={demo ? "Demo preview" : undefined} /></>}>
      <div className="timeline-rows">
        {[session, weekly].map((view) => (
          <div className={`timeline-row status-${view.status}`} key={view.window.label}>
            <div className="timeline-row-head">
              <span className="qb-label">
                <WindowLabel window={view.window} settings={settings} />
                {settings.showWindowDurations && settings.windowLabelStyle !== "5H / 7D" && <em>{view.window.shortWindow}</em>}
              </span>
              <span className="timeline-clock" style={{ color: view.color }}>
                {settings.showResetTime ? view.resetText : view.badgeShort}
              </span>
            </div>
            <div className="timeline-track">
              <Bar view={view} settings={settings} quota={quota} />
              <div className="timeline-axis">
                <span>Now</span>
                <span>{view.countdown} left</span>
                <span>Reset</span>
              </div>
            </div>
            <div className="timeline-meta">
              {settings.showPercentageText && <strong style={{ color: view.color }}>{Math.round(view.displayPct)}%</strong>}
              {settings.showPaceLabels && <PaceBadge view={view} settings={settings} />}
              {settings.showForecastText && <span className="qb-forecast">{view.compactForecast}</span>}
            </div>
          </div>
        ))}
      </div>
    </WidgetShell>
  );
}

function CompactStack({ quotas, nowMs, settings, demo }: RenderWidgetProps) {
  const visible = quotas.filter((q) => isProviderEnabled(settings, q.provider)).slice(0, 3);
  if (visible.length === 0) return <EmptyWidget />;
  return (
    <WidgetShell className="widget-compact-stack" header={<HeaderText settings={settings} subtitle={demo ? "Demo preview" : "All providers"} />}>
      <div className="stack-rows">
        {visible.map((quota) => {
          const session = viewFor(quota.session, quota.provider, nowMs, settings);
          const weekly = viewFor(quota.weekly, quota.provider, nowMs, settings);
          return (
            <div className="stack-row" key={quota.accountID}>
              <div className="stack-provider">
                {settings.showProviderIcons && (
                  <span className="widget-provider-glyph" style={{ color: providerAccent(settings, quota.provider) }}>
                    <ProviderGlyph provider={quota.provider} size={15} />
                  </span>
                )}
                {settings.showProviderNames && <span>{quotaDisplayTitle(quota)}</span>}
              </div>
              {[session, weekly].map((view) => (
                <div className={`stack-window status-${view.status}`} key={view.window.label}>
                  <div className="stack-window-top">
                    <span className="qb-label">
                      <WindowLabel window={view.window} settings={settings} />
                    </span>
                    {settings.showPercentageText && (
                      <strong style={{ color: view.color }}>{Math.round(view.displayPct)}%</strong>
                    )}
                  </div>
                  <Bar view={view} settings={settings} quota={quota} compact />
                  {settings.showResetTime && <span className="qb-reset">{view.countdown}</span>}
                </div>
              ))}
            </div>
          );
        })}
      </div>
      {settings.showForecastText && (
        <div className="stack-foot">
          {visible.map((q) => (
            <span key={q.accountID} className={`pace-pill pace-${viewFor(q.session, q.provider, nowMs, settings).status}`}>
              {PROVIDERS[q.provider].displayName} {viewFor(q.session, q.provider, nowMs, settings).badgeShort}
            </span>
          ))}
        </div>
      )}
    </WidgetShell>
  );
}

function AllInOne({ quotas, nowMs, settings, demo }: RenderWidgetProps) {
  const visible = quotas.filter((q) => isProviderEnabled(settings, q.provider));
  if (visible.length === 0) return <EmptyWidget />;
  return (
    <WidgetShell className="widget-all-in-one" header={<HeaderText settings={settings} subtitle={demo ? "Demo preview" : "All accounts"} />}>
      <div className="overview-list">
        {visible.map((quota) => {
          const session = viewFor(quota.session, quota.provider, nowMs, settings);
          const weekly = viewFor(quota.weekly, quota.provider, nowMs, settings);
          return (
            <div className="overview-item" key={quota.accountID}>
              <div className="overview-item-head">
                <ProviderTitle quota={quota} settings={{ ...settings, showProviderNames: true }} />
                <div className="overview-badges">
                  <PaceBadge view={session} settings={settings} />
                  {settings.showPaceLabels && <PaceBadge view={weekly} settings={settings} />}
                </div>
              </div>
              {[session, weekly].map((view) => (
                <div className={`overview-window status-${view.status}`} key={view.window.label}>
                  <div className="overview-window-top">
                    <span className="qb-label">
                      <WindowLabel window={view.window} settings={settings} />
                      {settings.showWindowDurations && settings.windowLabelStyle !== "5H / 7D" && <em>{view.window.shortWindow}</em>}
                    </span>
                    {settings.showPercentageText && <strong style={{ color: view.color }}>{Math.round(view.displayPct)}%</strong>}
                  </div>
                  <Bar view={view} settings={settings} quota={quota} compact />
                  <div className="overview-window-meta">
                    {settings.showResetTime && <span className="qb-reset">{view.resetText}</span>}
                    {settings.showForecastText && <span className="qb-forecast">{view.compactForecast}</span>}
                  </div>
                </div>
              ))}
            </div>
          );
        })}
      </div>
    </WidgetShell>
  );
}

export { PROVIDERS as widgetProviders };
