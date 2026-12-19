import { render } from "preact";
import { App, TrayPopover, WidgetWindow } from "./app.tsx";
import { isDesktop } from "./host.ts";
import "./styles.css";

const params = new URLSearchParams(window.location.search);
const surface = params.get("surface");
const root = document.getElementById("app");
if (root) {
  if (surface === "tray") {
    document.body.classList.add("surface-tray");
    render(<TrayPopover />, root);
  } else if (surface === "widget") {
    document.body.classList.add("surface-widget");
    render(<WidgetWindow />, root);
  } else {
    render(<App />, root);
  }
}

// Installable PWA on web; Tauri desktop/mobile shells do not use the service worker.
if ("serviceWorker" in navigator && !isDesktop() && location.protocol.startsWith("http")) {
  window.addEventListener("load", () => {
    navigator.serviceWorker.register("./sw.js").catch(() => undefined);
  });
}
