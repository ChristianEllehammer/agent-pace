"use strict";

const $ = id => document.getElementById(id);
const icon = name => `<svg aria-hidden="true"><use href="#${name}"/></svg>`;

function bindSegmented(id, onSelect) {
  const group = document.getElementById(id);
  if (!group) return;
  group.addEventListener("click", (e) => {
    const btn = e.target.closest("button");
    if (!btn || !group.contains(btn)) return;
    group.querySelectorAll("button").forEach(b => {
      const active = b === btn;
      b.setAttribute("aria-pressed", active ? "true" : "false");
    });
    onSelect(btn);
  });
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
      btn.disabled = true;
      btn.textContent = ok ? "Copied" : "Select & copy";
      if (status) status.textContent = ok ? "Copied to clipboard" : "Copy failed";
      setTimeout(() => { btn.disabled = false; btn.textContent = original; if (status) status.textContent = ""; }, 1800);
    });
  });
}
const systemTheme = matchMedia("(prefers-color-scheme: dark)");
let preferred;
try { preferred = localStorage.getItem("agentpace-theme"); } catch { /* Storage is optional. */ }

function setTheme(element, theme, button) {
  element.dataset.theme = theme;
  if (button) {
    button.setAttribute("aria-pressed", theme === "dark");
    button.innerHTML = icon(theme === "dark" ? "sun" : "moon");
  }
}

function siteTheme() {
  const theme = preferred || (systemTheme.matches ? "dark" : "light");
  setTheme(document.documentElement, theme, $("site-theme"));
  setTheme($("studio"), theme, $("studio-theme"));
  document.querySelector('meta[name="theme-color"]').content = theme === "dark" ? "#151e24" : "#f7f8f8";
}
$("site-theme").onclick = () => {
  preferred = document.documentElement.dataset.theme === "dark" ? "light" : "dark";
  try { localStorage.setItem("agentpace-theme", preferred); } catch { /* Private browsing. */ }
  siteTheme();
};
$("studio-theme").onclick = () => {
  setTheme($("studio"), $("studio").dataset.theme === "dark" ? "light" : "dark", $("studio-theme"));
};
systemTheme.addEventListener("change", () => { if (!preferred) siteTheme(); });

function disclosure(toggle, content, mobile = false) {
  function show(open) {
    toggle.setAttribute("aria-expanded", open);
    if (!mobile) content.hidden = !open;
  }
  const expanded = () => toggle.getAttribute("aria-expanded") === "true";
  toggle.onclick = () => show(!expanded());
  document.addEventListener("keydown", event => {
    if (expanded() && event.key === "Escape") {
      show(false);
      toggle.focus();
    }
  });
  const outside = event => {
    if (!toggle.contains(event.target) && !content.contains(event.target)) show(false);
  };
  document.addEventListener("click", outside);
  document.addEventListener("focusin", outside);
  if (mobile) content.onclick = () => show(false);
  else $("dismiss").onclick = () => { show(false); toggle.focus(); };
}
disclosure($("nav-toggle"), $("links"), true);
disclosure($("readout"), $("popover"));

// Sample clock: Wednesday 14:32. Each window is [quota left, minutes until reset].
const sources = {
  Codex: "App server", Claude: "Hook or OAuth", Antigravity: "agy CLI", Copilot: "GitHub API",
  Gemini: "JSON hook", Cursor: "JSON hook", Windsurf: "JSON hook", OpenRouter: "JSON hook"
};
const accounts = [
  ["Codex", "Personal", [76,186], [62,4980]],
  ["Codex", "Work", [58,174], [47,4620]],
  ["Claude", "Personal", [28,144], [32,5340]],
  ["Antigravity", "Work", [64,189], [72,7065]],
  ["Copilot", "Work", [86,216], [81,6570]],
  ["Gemini", "Personal", [43,108], [51,4830]]
];
const previews = [...accounts, ["Cursor","Work",[91,246],[54,6450]],
  ["Windsurf","Work",[95,264],[71,6550]], ["OpenRouter","Personal",[88,210],[68,6050]]];
const primary = [accounts[0], accounts[2], accounts[3]];
const providerIcons = Object.fromEntries([...$("prov-seg").querySelectorAll("button")]
  .map(button => [button.dataset.p, button.querySelector("img").getAttribute("src")]));
const logo = (name, size = 20) =>
  `<img alt="" src="${providerIcons[name.toLowerCase()]}" width="${size}" height="${size}">`;
const providers = [...new Set(accounts.map(a => a[0]))];
const period = ["Session", "Weekly"];
const lengths = [300, 10080];

function duration(minutes) {
  const n = Math.round(minutes), hours = Math.floor(n / 60);
  if (hours >= 24) return `${Math.floor(hours/24)}d ${hours%24}h`;
  return hours ? `${hours}h ${String(n%60).padStart(2,"0")}m` : `${n}m`;
}

function clock(minutes, use24h = true) {
  const t = 872 + minutes, h = Math.floor(t/60)%24, m = String(t%60).padStart(2,"0");
  const day = t < 1440 ? "" : ["Wed","Thu","Fri","Sat","Sun","Mon","Tue"][Math.floor(t/1440)%7]+" ";
  return day + (use24h ? `${String(h).padStart(2,"0")}:${m}` : `${h%12 || 12}:${m}${h >= 12 ? "pm" : "am"}`);
}

function paceInfo(left, time) {
  const delta = Math.round(left - time);
  const status = delta > 5 ? "good" : delta < -5 ? "hot" : "pace";
  const label = {good:"Under pace", pace:"On pace", hot:"Over pace"}[status];
  return {left, time, delta, status, label};
}

function reading(account, windowIndex) {
  const [left, minutes] = account[windowIndex+2];
  return {...paceInfo(left, minutes / lengths[windowIndex] * 100), minutes, windowIndex};
}

const badge = m => `<span class="badge ${m.status}"><i class="pulse"></i>${m.label}</span>`;
function meter(m, days = false) {
  const gap = m.status === "hot" ? `<i class="hatch" style="left:${m.left}%;width:${m.time-m.left}%"></i>` : "";
  return `<span class="meter ${m.status}" role="img" aria-label="${m.left}% left, even pace at ${Math.round(m.time)}%, ${m.label}">
    <i class="fill" style="width:${m.left}%"></i>${gap}${days ? '<i class="days"></i>' : ""}
    <i class="tick" style="left:${m.time}%"></i></span>`;
}
function spark(account, w) {
  const patterns = [[0,0,2,2,6,6,7,10,10,10,14,14,15,17,17],
    [0,2,3,6,9,9,12,16,16,16,17,21,21,24,24],
    [0,1,2,2,3,4,10,10,13,20,20,22,29,30,31],
    [0,4,4,4,6,7,9,9,10,14,16,16,18,19,20]];
  const i = accounts.indexOf(account), id = "spark"+i+w, pts = patterns[(i+w)%4];
  const path = pts.map((v,j) => (j ? "L" : "M") + (3+j*6.4)+","+(6+v)).join(" ");
  const end = 6+pts.at(-1), future = end+pts.at(-1)*.28;
  return `<svg class="spark" viewBox="0 0 126 52" preserveAspectRatio="none" aria-hidden="true">
    <defs><linearGradient id="${id}" x2="0" y2="1"><stop stop-color="currentColor" stop-opacity=".28"/><stop offset="1" stop-color="currentColor" stop-opacity=".01"/></linearGradient></defs>
    <path d="${path} V51H3Z" fill="url(#${id})"/><path d="M92.6 ${end} L123 ${future-6}v12Z" fill="currentColor" opacity=".14"/>
    <path d="M92.6 3V50" opacity=".38" stroke-dasharray="2 3"/><path d="${path}" stroke-width="2.3"/>
    <path d="M92.6 ${end}L123 ${future}" stroke-dasharray="3 3"/><circle cx="92.6" cy="${end}" r="3.6" fill="currentColor" stroke="var(--surface)"/></svg>`;
}

function card(account, w, detail) {
  const m = reading(account,w);
  const empty = (lengths[w]-m.minutes)*m.left/(100-m.left);
  const lasts = empty >= m.minutes;
  return `<article class="card panel ${m.status}">
    <div class="row between"><div class="row">${logo(account[0],29)}
      <div><b>${detail ? period[w] : account[0]}</b><small>${account[1]}</small></div></div>${badge(m)}</div>
    <div class="figure row between"><div>${m.left}<span>%</span><small>left</small></div>${spark(account,w)}</div>
    ${meter(m,w)}
    <div class="reset row">${icon("clock")} Resets in <b>${duration(m.minutes)}</b><span>${clock(m.minutes)}</span></div>
    <div class="forecast row">${icon(lasts ? (m.status === "pace" ? "lab" : "good") : "hot")}
      ${lasts ? "Lasts until reset" : "Runs out in "+duration(empty)}</div>
  </article>`;
}

let win = 0;
let selected = "";
function renderAccounts() {
  const rows = accounts.filter(a => {
    const filter = $("filter").value;
    if (filter === "Over pace") return reading(a,win).status === "hot";
    return filter === "All accounts" || a[1] === filter;
  });
  $("count").textContent = rows.length;
  $("pace-column").textContent = "Pace · "+(win ? "7d" : "5h");
  $("accounts").innerHTML = rows.map(a => {
    const m = reading(a,win);
    return `<tr><th scope="row"><span class="row">${logo(a[0])}<span>${a[0]} <small>${a[1]}</small></span></span></th>
      ${[0,1].map(w => {
        const value = reading(a,w);
        return `<td><div class="row">${meter(value)}<b>${value.left}%</b></div></td>`;
      }).join("")}
      <td>${duration(a[2][1])}</td><td class="${m.status}"><span class="row">${icon(m.status === "pace" ? "lab" : m.status)}${m.label}</span></td></tr>`;
  }).join("") || '<tr><td colspan="5">No accounts match this filter.</td></tr>';
}

function renderStudio() {
  const active = accounts.filter(a => a[0] === selected);
  $("overview").setAttribute("aria-pressed", !selected);
  $("connected").querySelectorAll("button").forEach(b => b.setAttribute("aria-pressed", b.value === selected));
  $("mobile-provider").value = selected;
  $("view-name").textContent = selected || "Overview";
  $("cards").classList.toggle("detail", !!selected);
  $("cards").innerHTML = selected
    ? active.map(a => [win,1-win].map(w => card(a,w,true)).join("")).join("")
    : primary.map(a => card(a,win,false)).join("");
  renderAccounts();
}

$("sources").innerHTML = Object.entries(sources).map(([name, source]) =>
  `<div>${logo(name,30)}<b>${name}</b><small>${source}</small></div>`).join("");
$("connected").innerHTML = providers.map(name =>
  `<button value="${name}">${logo(name,18)}${name}${name === "Codex" ? "<small>2</small>" : ""}</button>`).join("");
providers.forEach(name => $("mobile-provider").add(new Option(name,name)));
$("pop-accounts").innerHTML = accounts.map(a =>
  `<button value="${a[0]}">${logo(a[0])}<span>${a[0]}<small>${a[1]}</small></span>
    ${[0,1].map(w => `<span>${a[w+2][0]}% · ${w ? "7d" : "5h"}${meter(reading(a,w))}</span>`).join("")}</button>`).join("");
function selectProvider(name) {
  selected = name;
  renderStudio();
}
$("overview").onclick = () => selectProvider("");
$("mobile-provider").onchange = e => selectProvider(e.target.value);
$("connected").querySelectorAll("button").forEach(b => b.onclick = () => selectProvider(b.value));
$("pop-accounts").querySelectorAll("button").forEach(b => b.onclick = () => {
  selectProvider(b.value);
  $("dismiss").click();
});
$("filter").onchange = renderAccounts;
bindSegmented("window-seg", b => { win = Number(b.value); renderStudio(); });

// Extrapolate the average rate over the elapsed part of a seven-day window.
function renderLab() {
  const left = Number($("sl-left").value), time = Number($("sl-time").value);
  const m = paceInfo(left,time);
  $("lbl-left").textContent = left+"%";
  $("lbl-time").textContent = time+"%";
  $("sl-left").setAttribute("aria-valuetext", left+" percent");
  $("sl-time").setAttribute("aria-valuetext", time+" percent");
  $("lab-status").innerHTML = badge(m);
  $("lab-meter").innerHTML = meter(m,true);
  const elapsed = 100-time;
  const rate = elapsed ? (100-left)/elapsed : 0;
  const end = left-rate*time;
  const forecast = !time ? "Reset due now" : !left ? "Quota depleted" :
    !elapsed ? "Waiting for usage history" :
    end < -.0001 ? "Runs out in "+duration(lengths[1]*left/rate/100) :
    Math.round(end)+"% left at reset";
  const explanation = m.status === "pace" ? "You’re within five points of even pace." :
    m.delta > 0 ? `You have ${m.delta} points of quota in reserve.` :
    `The hatched gap shows a deficit of ${-m.delta} points.`;
  $("forecast").textContent = forecast;
  $("lab-explain").textContent = explanation+" "+forecast+".";
  const x = t => 44+t*5.25, y = q => 211-Math.max(0,q)*1.9;
  const point = (t,q) => x(t)+","+y(q);
  const now = point(elapsed,left);
  const project = factor => point(rate ? Math.min(100,elapsed+left/(rate*factor)) : 100, left-rate*factor*time);
  const history = [0,.07,.19,.25,.29,.45,.54,.56,.67,.75,.91,1]
    .map((v,i) => point(elapsed*i/11,100-(100-left)*v)).join(" ");
  const grid = [0,25,50,75,100].map(v =>
    `<path d="M44 ${y(v)}H569" stroke="var(--line)"/><text x="36" y="${y(v)+5}" text-anchor="end">${v}%</text>`).join("");
  $("lab-preview").parentElement.className = "projection " + m.status;
  $("lab-preview").innerHTML = `<svg class="chart ${m.status}" viewBox="0 0 585 254" role="img" aria-label="Weekly quota projection. ${forecast}.">
    <defs><linearGradient id="wash" x2="0" y2="1"><stop stop-color="var(--mint)" stop-opacity=".24"/><stop offset="1" stop-color="var(--mint)" stop-opacity=".02"/></linearGradient></defs>
    ${grid}<path d="M44 21L569 211" stroke="var(--sub)" stroke-dasharray="4 5"/>
    ${elapsed ? `<polygon points="44,211 ${history} ${x(elapsed)},211" fill="url(#wash)"/>
      <polyline points="${history}" stroke="var(--mint)" stroke-width="3" fill="none"/>` : ""}
    <path d="M${x(elapsed)} 21V211" stroke="var(--sub)" stroke-dasharray="3 4"/>
    ${elapsed && time ? `<polygon points="${now} ${project(1.2)} 569,${y(left-rate*1.2*time)} ${project(.8)}" fill="var(--tone)" opacity=".23"/>
      <path d="M${now}L${project(1)}" stroke="var(--tone)" stroke-width="3" stroke-dasharray="6 5"/>` : ""}
    <circle cx="${x(elapsed)}" cy="${y(left)}" r="6" fill="var(--mint)" stroke="var(--surface)" stroke-width="2"/>
    ${elapsed > 15 ? '<text x="44" y="239">Start</text>' : ""}
    <text x="${x(elapsed)}" y="239" text-anchor="${elapsed < 8 ? "start" : elapsed > 92 ? "end" : "middle"}" fill="var(--ink)">Now</text>
    ${time > 15 ? '<text x="569" y="239" text-anchor="end">Reset</text>' : ""}</svg>`;
}
$("sl-left").oninput = $("sl-time").oninput = renderLab;

let activeProv = "codex", showPaceLabels = false, use24h = true;
const layouts = ["Pace-Tick Bars", "Dual Split Tiles", "Native Twin Rings",
  "Countdown Timeline", "3-in-1 Compact Stack", "All-in-One Overview"];
function ring(m, title) {
  const angle = m.time * Math.PI / 50;
  return `<div class="ring ${m.status}">
    <svg viewBox="0 0 84 84" aria-hidden="true">
      <circle cx="42" cy="42" r="36" stroke="var(--rail)"/>
      <circle cx="42" cy="42" r="36" stroke="var(--tone)" pathLength="100" stroke-dasharray="${m.left} 100" transform="rotate(-90 42 42)"/>
      <circle cx="${42+36*Math.sin(angle)}" cy="${42-36*Math.cos(angle)}" r="4" fill="var(--ink)" stroke="var(--surface)" stroke-width="1.5"/>
    </svg>
    <div>${m.left}%<small>${title}</small></div></div>`;
}

function widget(kind, account) {
  const head = `<div class="row between"><b class="row">${logo(account[0],18)}${account[0]} · ${account[1]}</b><small>Remaining</small></div>`;
  const label = m => showPaceLabels ? `<small class="${m.status}">${m.label}</small>` : "";
  const reset = m => `<small>${duration(m.minutes)} · ${clock(m.minutes,use24h)}</small>`;
  const windows = a => [reading(a,0),reading(a,1)];
  let body;
  if (kind < 4) {
    body = head + '<div class="values">' + windows(account).map((m,w) => {
      const title = period[w] + (w ? " · 7d" : " · 5h");
      if (kind === 1) return `<div><small>${title}</small><strong>${m.left}%</strong>${meter(m)}${reset(m)}${label(m)}</div>`;
      if (kind === 2) return `<div>${ring(m,period[w])}${reset(m)}${label(m)}</div>`;
      const first = kind === 0 ? `<b>${title}</b>${reset(m)}` :
        `<strong>${duration(m.minutes)}</strong><small>${period[w]} · ${clock(m.minutes,use24h)}</small>`;
      return `<div><div class="row between">${first}<strong>${m.left}%</strong></div>${meter(m,w)}${label(m)}</div>`;
    }).join("") + "</div>";
  } else {
    const stack = kind === 4;
    body = stack ? '<div class="matrix"><span></span><small>Session</small><small>Weekly</small></div>' : "";
    body += primary.map(a => {
      const name = `<b class="row">${logo(a[0],16)}${a[0]}</b>`;
      return `<div class="matrix">${stack ? name : `<div class="row between">${name}<small>${a[1]}</small></div>`}
        ${windows(a).map((m,w) => `<div>
          <div class="row between">${stack ? `<b>${m.left}%</b><small>${duration(m.minutes)}</small>` :
            `<small>${period[w]}</small><b>${m.left}%</b>`}</div>
          ${meter(m)}${stack ? "" : reset(m)+label(m)}</div>`).join("")}</div>`;
    }).join("");
  }
  return `<figure class="layout-${kind}"><div class="widget">${body}</div><figcaption>${layouts[kind]}</figcaption></figure>`;
}
function renderStage() {
  const account = previews.find(a => a[0].toLowerCase() === activeProv);
  $("hero-widgets").innerHTML = layouts.map((_,kind) => widget(kind,account)).join("");
  $("iphone-time").textContent = clock(0,use24h);
  const weekly = reading(account,1);
  $("iphone-lock").innerHTML = `<div class="rect"><div class="row between"><b>${account[0]}</b>${showPaceLabels ? weekly.label : ""}</div>
    ${[0,1].map(w => {
      const m = reading(account,w);
      return `<div class="row">${w ? "7d" : "5h"}${meter(m)}<b>${m.left}%</b></div>`;
    }).join("")}</div>${ring(weekly,"")}`;
}
bindSegmented("prov-seg", b => { activeProv = b.dataset.p; renderStage(); });
bindSegmented("theme-seg", b => setTheme($("gallery"),b.dataset.t));
bindSegmented("header-seg", b => $("gallery").classList.toggle("mono",b.dataset.h === "mono"));
bindSegmented("labels-seg", b => { showPaceLabels = b.dataset.l === "on"; renderStage(); });
bindSegmented("clock-seg", b => { use24h = b.dataset.c === "24"; renderStage(); });

$("gallery").dataset.theme = "dark";
siteTheme();
renderStudio();
renderLab();
renderStage();
initCopyButtons();
