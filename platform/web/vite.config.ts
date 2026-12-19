import { defineConfig } from "vite";
import { resolve } from "node:path";

const root = resolve(__dirname, "../ui");
const outDir = resolve(__dirname, "dist");

export default defineConfig({
  root,
  base: "./",
  publicDir: resolve(__dirname, "public"),
  esbuild: {
    jsx: "automatic",
    jsxImportSource: "preact",
  },
  server: {
    fs: { allow: [resolve(__dirname, "..")] },
  },
  build: {
    outDir,
    emptyOutDir: true,
    target: "es2022",
  },
});
