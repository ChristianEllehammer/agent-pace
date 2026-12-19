import type { TrackedProvider } from "@agentpace/core";
import { PROVIDERS } from "@agentpace/core";

/** Minimal geometric provider glyphs (no third-party assets). */
export function ProviderGlyph({ provider, size = 16 }: { provider: TrackedProvider; size?: number }) {
  const common = {
    width: size,
    height: size,
    viewBox: "0 0 24 24",
    fill: "none",
    stroke: "currentColor",
    "stroke-width": 2.1,
    "stroke-linecap": "round" as const,
    "stroke-linejoin": "round" as const,
    "aria-hidden": true,
  };
  switch (provider) {
    case "codex":
      return (
        <svg {...common}>
          <path d="M8.5 6 3 12l5.5 6M15.5 6 21 12l-5.5 6M13.5 4l-3 16" />
        </svg>
      );
    case "claude":
      return (
        <svg {...common}>
          <path d="M12 3v18M4.2 7.5l15.6 9M19.8 7.5l-15.6 9" />
          <circle cx="12" cy="12" r="2.4" fill="currentColor" stroke="none" />
        </svg>
      );
    case "antigravity":
      return (
        <svg {...common}>
          <path d="M4 19 12 5l8 14M7.2 14h9.6" />
          <circle cx="12" cy="5" r="1.6" fill="currentColor" stroke="none" />
        </svg>
      );
    case "gemini":
      return (
        <svg {...common}>
          <path d="M12 2c.6 5.4 4.6 9.4 10 10-5.4.6-9.4 4.6-10 10-.6-5.4-4.6-9.4-10-10 5.4-.6 9.4-4.6 10-10Z" />
        </svg>
      );
    case "copilot":
      return (
        <svg {...common}>
          <rect x="3.5" y="7" width="17" height="11" rx="4" />
          <path d="M8 11v2M16 11v2M9 15.5h6" />
          <path d="M12 3v4" />
        </svg>
      );
    case "cursor":
      return (
        <svg {...common}>
          <path d="M5 3.5 19 12l-6.4 1.7L9 20Z" />
        </svg>
      );
    case "windsurf":
      return (
        <svg {...common}>
          <path d="M3 9c3-4 6-4 9 0s6 4 9 0M3 15c3-4 6-4 9 0s6 4 9 0" />
        </svg>
      );
    case "openrouter":
      return (
        <svg {...common}>
          <path d="M3 12h6l4-5h5M3 12h6l4 5h5M18 4l3 3-3 3M18 11l3 3-3 3" />
        </svg>
      );
  }
}

export function ProviderIcon({ provider, size = 18 }: { provider: TrackedProvider; size?: number }) {
  const meta = PROVIDERS[provider];
  return (
    <span
      className="provider-icon"
      style={{ width: size + 12, height: size + 12, color: meta.accentHex, background: `${meta.accentHex}1f` }}
      title={meta.displayName}
    >
      <ProviderGlyph provider={provider} size={size} />
    </span>
  );
}

type NavIconName = "overview" | "widgets" | "providers" | "lab" | "settings" | "sync";

export function NavIcon({ name, size = 18 }: { name: NavIconName; size?: number }) {
  const common = {
    width: size,
    height: size,
    viewBox: "0 0 24 24",
    fill: "none",
    stroke: "currentColor",
    "stroke-width": 1.9,
    "stroke-linecap": "round" as const,
    "stroke-linejoin": "round" as const,
    "aria-hidden": true,
  };
  switch (name) {
    case "overview":
      return (
        <svg {...common}>
          <rect x="3" y="3" width="7.5" height="7.5" rx="2" />
          <rect x="13.5" y="3" width="7.5" height="7.5" rx="2" />
          <rect x="3" y="13.5" width="7.5" height="7.5" rx="2" />
          <rect x="13.5" y="13.5" width="7.5" height="7.5" rx="2" />
        </svg>
      );
    case "widgets":
      return (
        <svg {...common}>
          <rect x="3" y="4" width="18" height="16" rx="3" />
          <path d="M7 14h4M7 10h10M15 14h2" />
        </svg>
      );
    case "providers":
      return (
        <svg {...common}>
          <circle cx="7" cy="7" r="3" />
          <circle cx="17" cy="17" r="3" />
          <path d="M10 7h4a3 3 0 0 1 3 3v4M7 10v4a3 3 0 0 0 3 3h4" />
        </svg>
      );
    case "lab":
      return (
        <svg {...common}>
          <path d="M3 14h4l3.5-9 4 15 3.5-9h3" />
        </svg>
      );
    case "settings":
      return (
        <svg {...common}>
          <circle cx="12" cy="12" r="3.2" />
          <path d="M12 2.5v2.2M12 19.3v2.2M2.5 12h2.2M19.3 12h2.2M5.3 5.3l1.6 1.6M17.1 17.1l1.6 1.6M18.7 5.3l-1.6 1.6M6.9 17.1l-1.6 1.6" />
        </svg>
      );
    case "sync":
      return (
        <svg {...common}>
          <path d="M20 11a8 8 0 0 0-14.7-4.3L4 8M4 13a8 8 0 0 0 14.7 4.3L20 16M4 4v4h4M20 20v-4h-4" />
        </svg>
      );
  }
}
