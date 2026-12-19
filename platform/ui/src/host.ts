import type { HostAdapter, HttpResponse, FileReadResult, CommandOptions } from "@agentpace/core";

declare global {
  interface Window {
    __TAURI__?: {
      core?: { invoke: <T = unknown>(cmd: string, args?: Record<string, unknown>) => Promise<T> };
      event?: { listen: (name: string, handler: (event: { payload: unknown }) => void) => Promise<() => void> };
    };
  }
}

const ALLOWED = new Set(["api.anthropic.com", "api.github.com", "openrouter.ai"]);

export const tauriInvoke = async <T = unknown>(cmd: string, args?: Record<string, unknown>): Promise<T> => {
  const invoke = window.__TAURI__?.core?.invoke;
  if (!invoke) throw new Error("Tauri bridge unavailable");
  return invoke<T>(cmd, args);
};

export const isDesktop = (): boolean => typeof window.__TAURI__?.core?.invoke === "function";

function platformHint(): HostAdapter["platform"] {
  const ua = typeof navigator !== "undefined" ? navigator.userAgent.toLowerCase() : "";
  if (ua.includes("android")) return "android";
  if (ua.includes("win")) return "win32";
  if (ua.includes("mac")) return "darwin";
  if (ua.includes("linux")) return "linux";
  return "web";
}

const WEB_SECRET_PREFIX = "agentpace.secret.";

function webLocalGet(key: string): string | null {
  try {
    return localStorage.getItem(key);
  } catch {
    return null;
  }
}

function webLocalSet(key: string, value: string): void {
  try {
    localStorage.setItem(key, value);
  } catch {
    // Storage can be unavailable in private mode.
  }
}

export function createHost(): HostAdapter {
  if (isDesktop()) {
    return {
      platform: platformHint(),
      nowMs: () => Date.now(),
      homeDir: () => "",
      async readFile(path: string, options?: { maxBytes?: number; tail?: boolean }): Promise<FileReadResult | null> {
        try {
          return await tauriInvoke<FileReadResult | null>("read_file", {
            path,
            maxBytes: options?.maxBytes ?? null,
            tail: options?.tail ?? false,
          });
        } catch {
          return null;
        }
      },
      async listNewestJsonl(root: string, options?: { recentDays?: number; nowMs?: number; maxAgeMs?: number }) {
        try {
          return await tauriInvoke<{ path: string; mtimeMs: number } | null>("list_newest_jsonl", {
            root,
            recentDays: options?.recentDays ?? null,
            nowMs: options?.nowMs ?? null,
            maxAgeMs: options?.maxAgeMs ?? null,
          });
        } catch {
          return null;
        }
      },
      async runCommand(binary: string, args: string[], options?: CommandOptions) {
        try {
          return await tauriInvoke<{ stdout: string; code: number } | null>("run_command", {
            binary,
            args,
            stdin: options?.stdin ?? null,
            timeoutMs: options?.timeoutMs ?? 6000,
            env: options?.env ?? null,
            stopWhenLine: options?.stopWhenLine ? undefined : null,
            stopWhenNeedle: options?.stopWhenLine ? (options.stopWhenLine.toString().includes("rateLimits") ? '"rateLimits"' : null) : null,
          });
        } catch {
          return null;
        }
      },
      async httpGet(url: string, headers: Record<string, string>, options?: { timeoutMs?: number; bearerToken?: string; maxBytes?: number }): Promise<HttpResponse | null> {
        try {
          return await tauriInvoke<HttpResponse | null>("http_get", {
            url,
            headers,
            timeoutMs: options?.timeoutMs ?? 8000,
            bearerToken: options?.bearerToken ?? null,
            maxBytes: options?.maxBytes ?? 131072,
          });
        } catch {
          return null;
        }
      },
      async getSecret(key: string) {
        try {
          return await tauriInvoke<string | null>("get_secret", { key });
        } catch {
          return webLocalGet(WEB_SECRET_PREFIX + key);
        }
      },
      async setSecret(key: string, value: string) {
        try {
          await tauriInvoke("set_secret", { key, value });
        } catch {
          webLocalSet(WEB_SECRET_PREFIX + key, value);
        }
      },
      async deleteSecret(key: string) {
        try {
          await tauriInvoke("delete_secret", { key });
        } catch {
          try {
            localStorage.removeItem(WEB_SECRET_PREFIX + key);
          } catch {
            // ignore
          }
        }
      },
      async keychainRead(service: string) {
        try {
          return await tauriInvoke<string | null>("keychain_read", { service });
        } catch {
          return null;
        }
      },
    };
  }

  // Web / PWA host: browser-local secrets, direct HTTPS for CORS-friendly providers,
  // all OS-level sources (CLI, local files, keychain) are unavailable by design.
  return {
    platform: "web",
    nowMs: () => Date.now(),
    homeDir: () => "",
    async readFile() {
      return null;
    },
    async getSecret(key: string) {
      return webLocalGet(WEB_SECRET_PREFIX + key);
    },
    async setSecret(key: string, value: string) {
      webLocalSet(WEB_SECRET_PREFIX + key, value);
    },
    async deleteSecret(key: string) {
      try {
        localStorage.removeItem(WEB_SECRET_PREFIX + key);
      } catch {
        // ignore
      }
    },
    async httpGet(url, headers, options) {
      try {
        const parsed = new URL(url);
        if (parsed.protocol !== "https:" || parsed.port !== "" || !ALLOWED.has(parsed.hostname) || parsed.username || parsed.password) return null;
        const controller = new AbortController();
        const timeout = setTimeout(() => controller.abort(), options?.timeoutMs ?? 8000);
        const reqHeaders: Record<string, string> = { ...headers };
        if (options?.bearerToken) reqHeaders.Authorization = `Bearer ${options.bearerToken}`;
        const res = await fetch(url, { headers: reqHeaders, signal: controller.signal, redirect: "error", cache: "no-store" });
        const body = await res.text();
        clearTimeout(timeout);
        const max = options?.maxBytes ?? 131072;
        if (body.length > max) return null;
        return { status: res.status, body };
      } catch {
        return null;
      }
    },
  };
}

export const APP_STATE_KEY = "agentpace.state.v1";

export async function readAppStateRaw(): Promise<string | null> {
  if (isDesktop()) {
    try {
      const data = await tauriInvoke<string | null>("read_app_state");
      if (data) return data;
    } catch {
      // fall through to localStorage
    }
  }
  return webLocalGet(APP_STATE_KEY);
}

export async function writeAppStateRaw(data: string): Promise<void> {
  if (isDesktop()) {
    try {
      await tauriInvoke("write_app_state", { data });
    } catch {
      // fall through
    }
  }
  webLocalSet(APP_STATE_KEY, data);
}
