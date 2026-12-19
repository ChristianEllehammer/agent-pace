/** OS capabilities the quota fetchers depend on. Each platform supplies its own implementation. */
export interface FileReadResult {
  text: string;
  mtimeMs: number;
}

export interface FileStatResult {
  path: string;
  mtimeMs: number;
}

export interface CommandOptions {
  stdin?: string;
  timeoutMs?: number;
  env?: Record<string, string>;
  stopWhenLine?: (line: string) => boolean;
}

export interface HttpOptions {
  timeoutMs?: number;
  bearerToken?: string;
  maxBytes?: number;
}

export interface HttpResponse {
  status: number;
  body: string;
}

export interface HostAdapter {
  nowMs(): number;
  homeDir(): string;
  readFile(path: string, options?: { maxBytes?: number; tail?: boolean }): Promise<FileReadResult | null>;
  /** Finds the most recently modified .jsonl file under root (optionally only in recent day folders). */
  listNewestJsonl?(
    root: string,
    options?: { recentDays?: number; nowMs?: number; maxAgeMs?: number },
  ): Promise<FileStatResult | null>;
  runCommand?(binary: string, args: string[], options?: CommandOptions): Promise<{ stdout: string; code: number } | null>;
  httpGet?(url: string, headers: Record<string, string>, options?: HttpOptions): Promise<HttpResponse | null>;
  getSecret(key: string): Promise<string | null>;
  setSecret(key: string, value: string): Promise<void>;
  deleteSecret(key: string): Promise<void>;
  /** Reads a credential from the OS keychain (e.g. Claude Code's "Claude Code-credentials" item). */
  keychainRead?(service: string): Promise<string | null>;
  /** Coarse platform hint for paths / binary resolution. */
  platform?: "darwin" | "win32" | "linux" | "android" | "web";
}

export type ProviderDataSource =
  | "codex app-server"
  | "codex session log"
  | "agy usage"
  | "Claude OAuth API"
  | "Claude local cache"
  | "GitHub Copilot API"
  | "OpenRouter API"
  | "In-app usage"
  | "Local JSON hook"
  | "Recent snapshot"
  | "Unavailable";

export interface FetchPreferences {
  allowClaudeKeychainOAuth?: boolean;
  disableKeychainAccess?: boolean;
  credentialUseAllowed?: boolean;
}

export interface InAppUsageEntry {
  sessionLeft: number;
  sessionResetsAt: number | string;
  weeklyLeft: number;
  weeklyResetsAt: number | string;
  updatedAt?: number | string;
}
