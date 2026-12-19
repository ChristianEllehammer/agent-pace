export type TrackedProvider =
  | "codex"
  | "claude"
  | "antigravity"
  | "gemini"
  | "copilot"
  | "cursor"
  | "windsurf"
  | "openrouter";

export interface ProviderMeta {
  readonly id: TrackedProvider;
  readonly displayName: string;
  readonly accentHex: string;
  readonly statusPageURL: string;
  readonly usageDashboardURL: string;
}

export const TRACKED_PROVIDERS: readonly TrackedProvider[] = [
  "codex",
  "claude",
  "antigravity",
  "gemini",
  "copilot",
  "cursor",
  "windsurf",
  "openrouter",
];

export const PRIMARY_PROVIDERS: readonly TrackedProvider[] = ["codex", "claude", "antigravity"];

export const PROVIDERS: Record<TrackedProvider, ProviderMeta> = {
  codex: {
    id: "codex",
    displayName: "Codex",
    accentHex: "#4F5EF7",
    statusPageURL: "https://status.openai.com",
    usageDashboardURL: "https://chatgpt.com/codex/settings/usage",
  },
  claude: {
    id: "claude",
    displayName: "Claude",
    accentHex: "#D97757",
    statusPageURL: "https://status.anthropic.com",
    usageDashboardURL: "https://claude.ai/settings/usage",
  },
  antigravity: {
    id: "antigravity",
    displayName: "Antigravity",
    accentHex: "#4185F4",
    statusPageURL: "https://status.cloud.google.com",
    usageDashboardURL: "https://aistudio.google.com",
  },
  gemini: {
    id: "gemini",
    displayName: "Gemini",
    accentHex: "#4285F4",
    statusPageURL: "https://status.cloud.google.com",
    usageDashboardURL: "https://aistudio.google.com",
  },
  copilot: {
    id: "copilot",
    displayName: "Copilot",
    accentHex: "#8B5CF6",
    statusPageURL: "https://www.githubstatus.com",
    usageDashboardURL: "https://github.com/settings/copilot",
  },
  cursor: {
    id: "cursor",
    displayName: "Cursor",
    accentHex: "#14B8A6",
    statusPageURL: "https://status.cursor.com",
    usageDashboardURL: "https://www.cursor.com/settings",
  },
  windsurf: {
    id: "windsurf",
    displayName: "Windsurf",
    accentHex: "#06B6D4",
    statusPageURL: "https://status.windsurf.com",
    usageDashboardURL: "https://windsurf.com/subscription",
  },
  openrouter: {
    id: "openrouter",
    displayName: "OpenRouter",
    accentHex: "#6366F1",
    statusPageURL: "https://status.openrouter.ai",
    usageDashboardURL: "https://openrouter.ai/credits",
  },
};

export function isTrackedProvider(value: unknown): value is TrackedProvider {
  return typeof value === "string" && (TRACKED_PROVIDERS as readonly string[]).includes(value);
}

export function providerOrder(provider: TrackedProvider): number {
  return TRACKED_PROVIDERS.indexOf(provider);
}
