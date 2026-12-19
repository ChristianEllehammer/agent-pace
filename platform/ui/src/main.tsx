import { render } from "preact";
import { App, TrayPopover, WidgetWindow } from "./app.tsx";
import { isDesktop } from "./host.ts";
import "./styles.css";

const params = new URLSearchParams(window.location.search);
const surface = params.get("surface");
const root = document.getElementById("app");
if (root) {
  if (surface === "tray") {
    document.documentElement.classList.add("surface-tray");
    document.body.classList.add("surface-tray");
    render(<TrayPopover />, root);
  } else if (surface === "widget") {
    document.documentElement.classList.add("surface-widget");
    document.body.classList.add("surface-widget");
    render(<WidgetWindow />, root);
  } else {
    render(<App />, root);
  }
}

// Bridge native tray/menu events into the same refresh event the UI already handles.
if (isDesktop() && window.__TAURI__?.event?.listen) {
  window.__TAURI__.event
    .listen("agentpace-refresh", () => {
      window.dispatchEvent(new CustomEvent("agentpace-refresh", { detail: "refresh" }));
    })
    .catch(() => undefined);
}

// Installable PWA on web; Tauri desktop/mobile shells do not use the service worker.
if ("serviceWorker" in navigator && !isDesktop() && location.protocol.startsWith("http")) {
  window.addEventListener("load", () => {
    navigator.serviceWorker.register("./sw.js").catch(() => undefined);
  });
}
