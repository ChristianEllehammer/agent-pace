"use strict";

const DATA = {
  codex: {
    name: "Codex", icon: "assets/icon-codex.png",
    s: { left: 99, time: 93, rst: "18:42", inT: "4h 39m" },
    w: { left: 15, time: 61, rst: "Tue 21:19", inT: "4d 7h" }
  },
  claude: {
    name: "Claude", icon: "assets/icon-claude.png",
    s: { left: 99, time: 89, rst: "18:30", inT: "4h 26m" },
    w: { left: 1, time: 40, rst: "Mon 09:00", inT: "2d 19h" }
  },
  antigravity: {
    name: "Antigravity", icon: "assets/icon-antigravity.png",
    s: { left: 92, time: 90, rst: "18:33", inT: "4h 29m" },
    w: { left: 86, time: 83, rst: "Thu 10:06", inT: "5d 20h" }
  },
  copilot: {
    name: "Copilot", icon: "assets/icon-copilot.png",
    s: { left: 84, time: 60, rst: "Jan 1", inT: "18d" },
    w: { left: 62, time: 60, rst: "Jan 1", inT: "18d" }
  },
  cursor: {
    name: "Cursor", icon: "assets/icon-cursor.png",
    s: { left: 91, time: 82, rst: "18:30", inT: "4h 6m" },
    w: { left: 54, time: 64, rst: "Jan 6", inT: "19d" }
  },
  gemini: {
    name: "Gemini", icon: "assets/icon-gemini.png",
    s: { left: 88, time: 72, rst: "07:45", inT: "17h 15m" },
    w: { left: 79, time: 74, rst: "Wed 18:00", inT: "5d 4h" }
  },
  windsurf: {
    name: "Windsurf", icon: "assets/icon-windsurf.png",
    s: { left: 95, time: 88, rst: "18:24", inT: "4h 24m" },
    w: { left: 71, time: 65, rst: "Jan 7", inT: "19d" }
  },
  openrouter: {
    name: "OpenRouter", icon: "assets/icon-openrouter.png",
    s: { left: 100, time: 70, rst: "07:45", inT: "16h 45m" },
    w: { left: 68, time: 60, rst: "Jan 6", inT: "18d" }
  }
};

const HERO_PROVIDERS = ["codex", "claude", "antigravity"];

function paceInfo(left, time) {
  const d = Math.round(left - time);
  if (d < -5) return { st: "hot", long: `${Math.abs(d)}% over pace`, short: `−${Math.abs(d)}% hot`, delta: d };
  if (d > 5) return { st: "good", long: `${d}% under pace`, short: "Under pace", delta: d };
  return { st: "pace", long: "On pace", short: "On pace", delta: d };
}

function barHtml(left, time, st, h = 4, mono = false) {
  const fillCol = mono ? "var(--w-ink)" : (st === "good" ? "var(--w-good)" : st === "hot" ? "var(--w-hot)" : "var(--w-pace)");
  const tickCol = mono ? "var(--w-muted)" : "var(--w-tick)";
  return `<div class="bar" style="height:${h}px"><div class="bar-fill" style="width:${Math.max(left, 2)}%;background:${fillCol}"></div><div style="position:absolute;top:-2.5px;bottom:-2.5px;left:${time}%;width:1.6px;border-radius:1px;background:${tickCol};opacity:0.88"></div></div>`;
}

function ringHtml(left, time, st, mono = false) {
  const r = 24, c = 2 * Math.PI * r, dash = (left / 100) * c;
  const a = (-90 + (time / 100) * 360) * Math.PI / 180;
  const tx = 31 + r * Math.cos(a), ty = 31 + r * Math.sin(a);
  const col = mono ? "var(--w-ink)" : (st === "good" ? "var(--w-good)" : st === "hot" ? "var(--w-hot)" : "var(--w-pace)");
  return `<div style="position:relative;width:62px;height:62px;flex-shrink:0">
    <svg width="62" height="62" viewBox="0 0 62 62" aria-hidden="true">
      <circle cx="31" cy="31" r="${r}" fill="none" stroke="var(--w-track)" stroke-width="5.5"/>
      <circle cx="31" cy="31" r="${r}" fill="none" stroke="${col}" stroke-width="5.5" stroke-linecap="round" stroke-dasharray="${dash.toFixed(1)} ${c.toFixed(1)}" transform="rotate(-90 31 31)"/>
      <circle cx="${tx.toFixed(1)}" cy="${ty.toFixed(1)}" r="3" fill="var(--w-tick)" stroke="var(--w-bg)" stroke-width="1.4"/>
    </svg>
    <div style="position:absolute;inset:0;display:flex;flex-direction:column;align-items:center;justify-content:center;line-height:1">
      <span style="font-size:13.5px;font-weight:650;color:var(--w-ink)">${left}%</span>
    </div>
  </div>`;
}

let activeProv = "codex";
let showPaceLabels = false;
let monoMode = false;
let use24h = true;

function pulseStageSwap(fn) {
  const el = document.getElementById("widgets");
  if (!el) { fn(); return; }
  el.classList.add("swapping");
  setTimeout(() => { fn(); el.classList.remove("swapping"); }, 90);
}

function fmtClock(str) {
  if (use24h) return str;
  return str.replace(/(\d{1,2}):(\d{2})/, (_, h, m) => {
    const hr = parseInt(h, 10);
    const suf = hr >= 12 ? "pm" : "am";
    const h12 = hr % 12 || 12;
    return `${h12}:${m}${suf}`;
  });
}

function renderStage() {
  const p = DATA[activeProv];
  const sp = paceInfo(p.s.left, p.s.time), wp = paceInfo(p.w.left, p.w.time);
  const monoFont = `font-family:ui-monospace,"SF Mono",Menlo,monospace`;

  // 09 · Raycast Matrix (All 3 Providers) — Flagship
  const all = HERO_PROVIDERS.map(k => DATA[k]);
  const w09 = `<div class="widget" style="justify-content:space-between;gap:6px">
    ${all.map(item => {
      const spi = paceInfo(item.s.left, item.s.time), wpi = paceInfo(item.w.left, item.w.time);
      return `<div style="display:grid;grid-template-columns:18px 1fr 1fr;gap:10px;align-items:center;padding:6px 9px;border-radius:var(--radius-widget-inner);background:var(--w-sub);border:1px solid var(--w-sub-border);flex:1">
        <img src="${item.icon}" style="width:15px;height:15px;object-fit:contain" alt="${item.name}" width="15" height="15"/>
        <div style="display:flex;flex-direction:column;gap:4px">
          <div class="wh"><strong style="font-size:12px;font-weight:600;color:var(--w-ink)">${item.s.left}%</strong><span style="${monoFont};font-size:9px;color:var(--w-muted)">${fmtClock(item.s.rst)}</span></div>
          ${barHtml(item.s.left, item.s.time, spi.st, 3.2, monoMode)}
        </div>
        <div style="display:flex;flex-direction:column;gap:4px">
          <div class="wh"><strong style="font-size:12px;font-weight:600;color:var(--w-ink)">${item.w.left}%</strong><span style="${monoFont};font-size:9px;color:var(--w-muted)">${fmtClock(item.w.rst)}</span></div>
          ${barHtml(item.w.left, item.w.time, wpi.st, 3.2, monoMode)}
        </div>
      </div>`;
    }).join("")}
  </div>`;

  // 02 · Monochrome Split (OpenAI Brand Editorial)
  const w02 = `<div class="widget" style="padding:14px 16px;justify-content:space-between">
    <div class="wh">
      <img src="${p.icon}" style="width:15px;height:15px;object-fit:contain" alt="${p.name}" width="15" height="15"/>
      <span style="font-size:10.5px;color:var(--w-muted);font-weight:500">${p.s.inT} · ${p.w.inT}</span>
    </div>
    <div style="display:grid;grid-template-columns:1fr 1fr;gap:18px;align-items:end">
      ${[["5h", p.s, sp], ["7d", p.w, wp]].map(([tag, d, pi]) => `
        <div style="display:flex;flex-direction:column;gap:7px">
          <div style="display:flex;align-items:baseline;justify-content:space-between">
            <span style="font-size:34px;font-weight:500;letter-spacing:-0.045em;line-height:0.95;color:var(--w-ink)">${d.left}<span style="font-size:14px;color:var(--w-faint)">%</span></span>
            ${showPaceLabels ? `<span class="pill ${pi.st}">${pi.short}</span>` : `<span style="font-size:10px;color:var(--w-faint)">${tag}</span>`}
          </div>
          ${barHtml(d.left, d.time, pi.st, 5.5, monoMode)}
          <span style="font-size:10px;color:var(--w-muted)">Resets ${fmtClock(d.rst)}</span>
        </div>`).join("")}
    </div>
  </div>`;

  // 01 · Pace-Tick Bars (Hairline Split)
  const w01 = `<div class="widget" style="padding:13px 15px;justify-content:space-between">
    <div style="display:flex;flex-direction:column;gap:5px">
      <div class="wh">
        <span style="display:inline-flex;align-items:baseline;gap:6px"><img src="${p.icon}" style="width:14px;height:14px;align-self:center" alt="" width="14" height="14"/><strong style="font-size:20px;font-weight:600;letter-spacing:-0.03em;color:var(--w-ink)">${p.s.left}%</strong><span style="font-size:10px;color:var(--w-faint)">5h</span></span>
        ${showPaceLabels ? `<span class="pill ${sp.st}">${sp.short}</span>` : `<span style="${monoFont};font-size:10px;color:var(--w-muted)">${p.s.inT} · ${fmtClock(p.s.rst)}</span>`}
      </div>
      ${barHtml(p.s.left, p.s.time, sp.st, 4.5, monoMode)}
    </div>
    <div style="height:1px;background:var(--w-sub-border)"></div>
    <div style="display:flex;flex-direction:column;gap:5px">
      <div class="wh">
        <span style="display:inline-flex;align-items:baseline;gap:6px"><strong style="font-size:20px;font-weight:600;letter-spacing:-0.03em;color:var(--w-ink)">${p.w.left}%</strong><span style="font-size:10px;color:var(--w-faint)">7d</span></span>
        ${showPaceLabels ? `<span class="pill ${wp.st}">${wp.short}</span>` : `<span style="${monoFont};font-size:10px;color:var(--w-muted)">${p.w.inT} · ${fmtClock(p.w.rst)}</span>`}
      </div>
      ${barHtml(p.w.left, p.w.time, wp.st, 4.5, monoMode)}
    </div>
  </div>`;

  // 03 · Native Twin Rings
  const w03 = `<div class="widget" style="padding:12px 14px;justify-content:center">
    <div style="display:grid;grid-template-columns:1fr 1fr;gap:10px;align-items:center">
      ${[["5h", p.s, sp, true], ["7d", p.w, wp, false]].map(([tag, d, pi, first]) => `
        <div style="display:flex;align-items:center;gap:9px">
          ${ringHtml(d.left, d.time, pi.st, monoMode)}
          <div style="display:flex;flex-direction:column;gap:3px;min-width:0">
            <span style="display:inline-flex;align-items:center;gap:5px;font-size:10px;font-weight:600;color:var(--w-faint)">${first ? `<img src="${p.icon}" style="width:14px;height:14px" alt="" width="14" height="14"/>` : ""}${tag}</span>
            ${showPaceLabels ? `<span class="pill ${pi.st}" style="align-self:flex-start">${pi.short}</span>` : ""}
            <span style="${monoFont};font-size:9.5px;color:var(--w-muted);line-height:1.3">${d.inT}<br/>${fmtClock(d.rst)}</span>
          </div>
        </div>`).join("")}
    </div>
  </div>`;

  const heroWidgets = document.getElementById("hero-widgets");
  if (heroWidgets) heroWidgets.innerHTML = w09 + w02 + w01 + w03;

  const iphoneLock = document.getElementById("iphone-lock");
  if (iphoneLock) {
    iphoneLock.innerHTML = `
      <div class="lock-rect">
        <div class="wh" style="margin-bottom:4px"><strong>${p.name}</strong><span style="opacity:.8">${wp.short}</span></div>
        <div style="display:flex;align-items:center;gap:4px;margin-bottom:3px"><span style="opacity:.7;width:16px">5H</span><div style="flex:1;height:4px;border-radius:9px;background:rgba(255,255,255,.22);position:relative"><div style="height:100%;width:${p.s.left}%;border-radius:9px;background:#fff"></div></div><strong>${p.s.left}%</strong></div>
        <div style="display:flex;align-items:center;gap:4px"><span style="opacity:.7;width:16px">7D</span><div style="flex:1;height:4px;border-radius:9px;background:rgba(255,255,255,.22);position:relative"><div style="height:100%;width:${Math.max(p.w.left,3)}%;border-radius:9px;background:#fff"></div></div><strong>${p.w.left}%</strong></div>
      </div>
      <div class="lock-circ">
        <svg width="46" height="46" viewBox="0 0 46 46" aria-hidden="true">
          <circle cx="23" cy="23" r="18" fill="none" stroke="rgba(255,255,255,.22)" stroke-width="4.2"/>
          <circle cx="23" cy="23" r="18" fill="none" stroke="#fff" stroke-width="4.2" stroke-linecap="round" stroke-dasharray="${((p.w.left/100)*2*Math.PI*18).toFixed(1)} ${(2*Math.PI*18).toFixed(1)}" transform="rotate(-90 23 23)"/>
        </svg>
        <div style="position:absolute;font-size:10px;font-weight:750;color:#fff">${p.w.left}%</div>
      </div>
    `;
  }

  const iphoneHome = document.getElementById("iphone-home");
  if (iphoneHome) {
    iphoneHome.innerHTML = `
      <div class="widget mini">
        <div class="wh" style="margin-bottom:6px"><span class="wb" style="font-size:11.5px"><img src="${p.icon}" style="width:13px;height:13px" alt="" width="13" height="13"/>${p.name}</span><span class="pill ${wp.st}">${wp.short}</span></div>
        <div style="display:flex;flex-direction:column;gap:6px">
          <div><div class="wh" style="font-size:10px;margin-bottom:2px"><span style="color:var(--w-muted)">Session</span><strong class="c-${sp.st}">${p.s.left}% · ${fmtClock(p.s.rst)}</strong></div>${barHtml(p.s.left, p.s.time, sp.st, 5)}</div>
          <div><div class="wh" style="font-size:10px;margin-bottom:2px"><span style="color:var(--w-muted)">Weekly</span><strong class="c-${wp.st}">${p.w.left}% · ${fmtClock(p.w.rst)}</strong></div>${barHtml(p.w.left, p.w.time, wp.st, 5)}</div>
        </div>
      </div>
    `;
  }

  const iphoneTime = document.getElementById("iphone-time");
  if (iphoneTime) iphoneTime.textContent = fmtClock("14:28");
}

function renderLab() {
  const slLeft = document.getElementById("sl-left");
  const slTime = document.getElementById("sl-time");
  if (!slLeft || !slTime) return;
  const left = +slLeft.value;
  const time = +slTime.value;
  document.getElementById("lbl-left").textContent = left + "%";
  document.getElementById("lbl-time").textContent = time + "%";
  const pi = paceInfo(left, time);
  const daysLeft = Math.round((time / 100) * 7 * 10) / 10;
  document.getElementById("lab-explain").innerHTML =
    pi.st === "hot"
      ? `<strong style="color:#f26c5d">Burning ${Math.abs(pi.delta)}% hot:</strong> ${left}% left with ${time}% of the week (~${daysLeft}d) remaining. The hatched zone shows your exact deficit.`
      : pi.st === "good"
      ? `<strong style="color:#34d399">${pi.delta}% under pace:</strong> Your quota bar extends past the vertical tick—you have plenty of headroom.`
      : `<strong style="color:#60a5fa">Right on pace:</strong> Your remaining quota matches the time remaining in the window.`;

  const preview = document.getElementById("lab-preview");
  if (preview) {
    preview.innerHTML = `
      <div class="widget" style="height:auto;gap:12px">
        <div class="wh"><span class="wb"><img src="assets/icon-codex.png" alt="" width="15" height="15"/>Codex</span><span class="pill ${pi.st}">${pi.long}</span></div>
        <div style="display:flex;flex-direction:column;gap:5px">
          <div class="wh"><span style="font-size:11.5px;color:var(--w-muted)">Weekly Remaining</span><strong class="c-${pi.st}" style="font-size:20px">${left}%</strong></div>
          ${barHtml(left, time, pi.st, 8)}
          <div class="wh" style="font-size:10.5px;color:var(--w-muted)"><span>Even-pace tick at ${time}%</span><span>~${daysLeft}d until reset</span></div>
        </div>
      </div>
    `;
  }
}

function bindSegmented(id, onSelect) {
  const group = document.getElementById(id);
  if (!group) return;
  group.addEventListener("click", (e) => {
    const btn = e.target.closest("button");
    if (!btn || !group.contains(btn)) return;
    group.querySelectorAll("button").forEach(b => {
      const active = b === btn;
      b.classList.toggle("active", active);
      b.setAttribute("aria-pressed", active ? "true" : "false");
    });
    onSelect(btn);
  });
}

function initControls() {
  bindSegmented("prov-seg", (btn) => {
    activeProv = btn.dataset.p;
    pulseStageSwap(renderStage);
  });
  bindSegmented("theme-seg", (btn) => {
    pulseStageSwap(() => { document.body.dataset.wtheme = btn.dataset.t; });
  });
  bindSegmented("header-seg", (btn) => {
    monoMode = btn.dataset.h === "mono";
    pulseStageSwap(renderStage);
  });
  bindSegmented("labels-seg", (btn) => {
    showPaceLabels = btn.dataset.l === "on";
    pulseStageSwap(renderStage);
  });
  bindSegmented("clock-seg", (btn) => {
    use24h = btn.dataset.c === "24";
    renderStage();
  });
  const slLeft = document.getElementById("sl-left");
  const slTime = document.getElementById("sl-time");
  if (slLeft) slLeft.addEventListener("input", renderLab);
  if (slTime) slTime.addEventListener("input", renderLab);
}

function initCopyButtons() {
  const status = document.getElementById("copy-status");
  document.querySelectorAll("[data-copy-target]").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const target = document.getElementById(btn.dataset.copyTarget);
      if (!target) return;
      const text = target.innerText;
      let ok = false;
      try {
        if (navigator.clipboard && window.isSecureContext) {
          await navigator.clipboard.writeText(text);
          ok = true;
        }
      } catch (_) { ok = false; }
      if (!ok) {
        const area = document.createElement("textarea");
        area.value = text;
        area.setAttribute("readonly", "");
        area.style.position = "fixed";
        area.style.opacity = "0";
        document.body.appendChild(area);
        area.select();
        try { ok = document.execCommand("copy"); } catch (_) { ok = false; }
        document.body.removeChild(area);
      }
      const original = btn.textContent;
      btn.textContent = ok ? "Copied" : "Select & copy";
      if (status) status.textContent = ok ? "Copied to clipboard" : "Copy failed";
      setTimeout(() => { btn.textContent = original; if (status) status.textContent = ""; }, 1800);
    });
  });
}

initControls();
initCopyButtons();
renderStage();
renderLab();
