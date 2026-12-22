// 240-MWii phone app. Talks to src/companion/CompanionServer.cpp: polls
// /api/state about once a second, reads /api/guide when the schedule changes
// or the window moves on, and sends /api/command for every button.
"use strict";

const $ = (id) => document.getElementById(id);
const HOUR = 3600 * 1000, SLOT = 30 * 60 * 1000;
const GUIDE_HOURS = 12;

let state = null;         // the last /api/state
let clockOff = 0;         // the Pi's clock minus this phone's
let guide = null;         // the last /api/guide that was ready
let picked = null;        // a program tapped in the guide: { name, s }
let wasLive = null;       // to switch tabs when the TV changes between live and not
let seeking = false;

const now = () => Date.now() + clockOff;

// ── Small helpers ──────────────────────────────────────────────────────────

function el(tag, cls, text) {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text !== undefined) e.textContent = text;
  return e;
}
function setText(id, text) { if ($(id).textContent !== text) $(id).textContent = text; }

function clock(ms) {
  const d = new Date(ms), h = d.getHours();
  return (h % 12 || 12) + ":" + String(d.getMinutes()).padStart(2, "0") + (h < 12 ? " AM" : " PM");
}
function duration(ms) {
  const s = Math.max(0, Math.floor(ms / 1000)), h = Math.floor(s / 3600);
  const mm = Math.floor(s % 3600 / 60), ss = String(s % 60).padStart(2, "0");
  return h ? h + ":" + String(mm).padStart(2, "0") + ":" + ss : mm + ":" + ss;
}

let toastTimer = 0;
function toast(text, keep) {
  clearTimeout(toastTimer);
  $("toast").textContent = text;
  $("toast").hidden = false;
  if (!keep) toastTimer = setTimeout(() => { $("toast").hidden = true; }, 2500);
}

async function api(path, body) {
  const opt = { signal: AbortSignal.timeout(8000) };
  if (body) {
    opt.method = "POST";
    opt.headers = { "Content-Type": "application/json" };
    opt.body = JSON.stringify(body);
  }
  const res = await fetch("/api/" + path, opt);
  const data = await res.json().catch(() => ({}));
  if (res.status === 401) { showPairing(); throw Object.assign(new Error("not paired"), { status: 401 }); }
  if (!res.ok) throw Object.assign(new Error(data.error || "THAT DIDN'T WORK"), { status: res.status, data });
  return data;
}

async function command(cmd, extra) {
  if (navigator.vibrate) navigator.vibrate(8);
  try {
    await api("command", { cmd, ...extra });
    pollSoon();
    return true;
  } catch (e) {
    if (e.status !== 401) toast(e.status ? e.message : "CAN'T REACH THE TV");
    return false;
  }
}

// ── Pairing ────────────────────────────────────────────────────────────────

function showPairing() {
  clearTimeout(pollTimer);
  $("app").hidden = true;
  $("sheet").hidden = true;
  $("toast").hidden = true;
  $("pair").hidden = false;
}
async function pairStep(work) {
  $("pairError").textContent = "";
  try { await work(); }
  catch (e) {
    $("pairError").textContent = e.status ? e.message : "CAN'T REACH THE TV";
    if (e.data && e.data.expired) { $("pairForm").hidden = true; $("pairStart").hidden = false; }
  }
}
$("pairStart").onclick = () => pairStep(async () => {
  await api("pair/start", {});
  $("pairStart").hidden = true;
  $("pairForm").hidden = false;
  $("pairCode").value = "";
  $("pairCode").focus();
});
$("pairForm").onsubmit = (ev) => {
  ev.preventDefault();
  pairStep(async () => {
    await api("pair/finish", { code: $("pairCode").value.trim() });
    start();
  });
};

// ── State ──────────────────────────────────────────────────────────────────

let pollTimer = 0, polling = false, pollAgain = false, misses = 0;

async function poll() {
  clearTimeout(pollTimer);
  if (polling) { pollAgain = true; return; }
  if (document.hidden) return;               // resumes on visibilitychange
  polling = true;
  try {
    state = await api("state");
    clockOff = state.now - Date.now();
    if (misses > 1) $("toast").hidden = true;
    misses = 0;
    render();
    if (!guide || guide.rev !== state.guideRev || guide.from < Math.floor(now() / SLOT) * SLOT)
      loadGuide();
  } catch (e) {
    if (e.status === 401) { polling = false; return; }
    if (++misses === 2) toast("CAN'T REACH THE TV - TRYING AGAIN", true);
  }
  polling = false;
  pollTimer = setTimeout(poll, pollAgain ? 150 : misses > 1 ? 3000 : 1000);
  pollAgain = false;
}
// After a button: a quicker look, so the screen answers it.
function pollSoon() {
  clearTimeout(pollTimer);
  if (polling) pollAgain = true;
  else pollTimer = setTimeout(poll, 250);
}
document.addEventListener("visibilitychange", () => {
  if (!document.hidden && !$("app").hidden) poll();
});

function render() {
  const t = state.theme || {};
  for (const [name, key] of [["--bg", "bg"], ["--text", "text"], ["--sec", "sec"], ["--dim", "dim"], ["--acc", "acc"]])
    if (/^#[0-9a-f]{6}$/i.test(t[key] || "")) document.documentElement.style.setProperty(name, t[key]);
  document.querySelector("meta[name=theme-color]").content = t.bg || "#0A0094";

  // A video from another module starts: its controls are on the REMOTE tab.
  // Back to live TV: the guide.
  const kind = state.live ? "live" : state.playing ? "video" : "";
  if (kind && kind !== wasLive) showTab(kind === "live" ? "guide" : "remote");
  if (kind) wasLive = kind;

  renderInfo();
  renderPlayer();
  renderOptions();
  markGuide();
}

// The buttons that depend on what's playing, on both tabs.
let optionsKey = "";
function renderOptions() {
  const s = state, list = [];
  if (s.playing) {
    if (s.skip) list.push(["skip", "SKIP", "INTRO / CREDITS"]);
    if (s.episodes) list.push(["episodes", "EPISODES", "OF THIS SHOW"]);
    list.push(["audio", "AUDIO", s.audio || "-"]);
    if (s.hasSub) list.push(["sub", "SUBTITLE", s.sub || "-"]);
    if (s.canCrop) list.push(["crop", "CROP", s.cropped ? "ON" : "OFF"]);
    if (s.quality) list.push(["quality", "QUALITY", s.quality]);
    if (s.live) list.push(["mute", "MUTE", s.muted ? "ON" : "VOL " + s.volume]);
  }
  list.push(["sleep", "SLEEP", s.sleep ? s.sleep + " MIN" : "OFF"]);
  const key = JSON.stringify(list);
  if (key === optionsKey) return;             // don't replace a button mid-tap
  optionsKey = key;
  for (const box of document.querySelectorAll(".options")) {
    box.replaceChildren(...list.map(([cmd, label, value]) => {
      const b = el("button", "btn", label);
      b.append(el("small", "clip", value));
      b.dataset.option = cmd;
      return b;
    }));
  }
}
document.addEventListener("click", (ev) => {
  const b = ev.target.closest("[data-option], [data-cmd], [data-jump]");
  if (!b) return;
  if (b.dataset.jump) command("jump", { ms: Number(b.dataset.jump) });
  else if (b.dataset.option === "episodes") showEpisodes();
  else command(b.dataset.option || b.dataset.cmd);
});

// ── Top half: the program ──────────────────────────────────────────────────

function pickedProgram() {
  if (!picked || !guide) return null;
  const ch = guide.channels.find((c) => c.name === picked.name);
  const i = ch ? ch.programs.findIndex((p) => p.s === picked.s) : -1;
  if (i < 0) return null;
  return { ch, num: guide.channels.indexOf(ch) + 1, p: ch.programs[i], next: ch.programs[i + 1] };
}

function renderInfo() {
  const sel = pickedProgram();
  const t = now();
  let channel = "", tag = "", title, episode = "", start = 0, end = 0, next = "";
  if (sel) {
    channel = "CH " + sel.num + "  " + sel.ch.name;
    tag = sel.p.s <= t && t < sel.p.e ? "ON NOW" : sel.p.s > t ? "LATER" : "ENDED";
    title = sel.p.t; episode = sel.p.d; start = sel.p.s; end = sel.p.e;
    if (sel.next) next = "NEXT " + clock(sel.next.s) + "  " + sel.next.t;
    $("watchBtn").textContent = "WATCH CH " + sel.num;
  } else if (state.live) {
    const a = state.airing;
    const ch = guide && guide.channels[state.channel];
    channel = "CH " + (state.channel + 1) + (ch ? "  " + ch.name : "");
    if (a) {
      tag = a.break ? "BREAK" : "ON TV";
      title = a.title; start = a.start; end = a.end;
      episode = a.episode && a.episode.toUpperCase() !== a.title.toUpperCase() ? a.episode : "";
      if (a.next) next = "NEXT " + clock(a.nextStart) + "  " + a.next;
    } else title = "NOTHING SCHEDULED";
  } else {
    title = state.playing ? "THE TV IS PLAYING A VIDEO" : "NOT WATCHING TV";
    episode = "TAP A CHANNEL BELOW TO WATCH IT";
  }
  setText("infoChannel", channel);
  setText("infoTag", tag);
  setText("infoTitle", title);
  setText("infoEpisode", episode);
  $("infoBar").hidden = !end;
  if (end) {
    $("infoBar").firstElementChild.style.width =
      Math.max(0, Math.min(100, (t - start) / (end - start) * 100)) + "%";
    setText("infoLeft", t < start ? "IN " + Math.ceil((start - t) / 60000) + " MIN"
                        : t < end ? Math.ceil((end - t) / 60000) + " MIN LEFT" : "");
  } else setText("infoLeft", "");
  setText("infoTime", end ? clock(start) + " - " + clock(end) : "");
  setText("infoNext", next);
  $("infoPick").hidden = !sel;
  $("infoLive").hidden = !!sel || !state.live;
}
function pick(p) {
  picked = p;
  renderInfo();
  markGuide();
}
$("unpickBtn").onclick = () => pick(null);
$("watchBtn").onclick = () => { if (picked) tune(picked.name); };
async function tune(name) {
  if (await command("tune", { name })) {
    toast("TUNING " + name);
    pick(null);
  }
}

// ── Bottom half: the guide ─────────────────────────────────────────────────

let loadingGuide = false, guideRetry = 0;
async function loadGuide() {
  if (loadingGuide || Date.now() < guideRetry) return;
  loadingGuide = true;
  try {
    const from = Math.floor(now() / SLOT) * SLOT;
    const g = await api("guide?from=" + from + "&hours=" + GUIDE_HOURS);
    if (g.ready) { guide = g; buildGuide(); }
    else {
      guide = null;
      guideRetry = Date.now() + 2000;
      $("grid").replaceChildren();
      $("guideMsg").textContent = g.message;
    }
    $("guideMsg").hidden = g.ready;
  } catch (e) { guideRetry = Date.now() + 2000; }
  loadingGuide = false;
}

const cssPx = (name) => parseFloat(getComputedStyle(document.documentElement).getPropertyValue(name));

function buildGuide() {
  const perMs = cssPx("--slot") / SLOT;
  const width = (guide.to - guide.from) * perMs;
  const rows = [];

  const times = el("div", "times");
  const c = el("div", "clock");
  c.id = "clock";
  times.append(c);
  for (let t = guide.from; t < guide.to; t += SLOT) times.append(el("div", "", clock(t)));
  rows.push(times);

  guide.channels.forEach((ch, i) => {
    const row = el("div", "chan");
    row.dataset.name = ch.name;
    const name = el("button", "name");
    name.append(el("b", "", String(i + 1)), el("span", "", ch.name));
    name.setAttribute("aria-label", "Watch channel " + (i + 1) + ", " + ch.name);
    const lane = el("div", "lane");
    lane.style.width = width + "px";
    for (const p of ch.programs) {
      const s = Math.max(p.s, guide.from), e = Math.min(p.e, guide.to);
      if (e <= s) continue;
      const b = el("button", "prog");
      b.dataset.s = p.s;
      b.dataset.e = p.e;
      b.style.left = (s - guide.from) * perMs + "px";
      b.style.width = (e - s) * perMs + "px";
      b.append(el("span", "", p.t), el("span", "", p.d || clock(p.s)));
      lane.append(b);
    }
    row.append(name, lane);
    rows.push(row);
  });
  const line = el("div");
  line.id = "nowLine";
  rows.push(line);
  $("grid").replaceChildren(...rows);
  markGuide();
}

// Highlights and the clock, without rebuilding (or moving) the grid.
function markGuide() {
  if (!guide || !$("nowLine") || !state) return;
  const t = now();
  setText("clock", clock(t));
  $("nowLine").style.left = cssPx("--chan") + (t - guide.from) * cssPx("--slot") / SLOT + "px";
  const onName = state.live && guide.channels[state.channel] ? guide.channels[state.channel].name : null;
  for (const row of document.querySelectorAll(".chan")) {
    row.classList.toggle("on", row.dataset.name === onName);
    const pickedHere = picked && picked.name === row.dataset.name;
    for (const b of row.lastElementChild.children) {
      b.classList.toggle("airing", b.dataset.s <= t && t < b.dataset.e);
      b.classList.toggle("picked", !!pickedHere && Number(b.dataset.s) === picked.s);
    }
  }
}
$("grid").onclick = (ev) => {
  const row = ev.target.closest(".chan");
  if (!row) return;
  const prog = ev.target.closest(".prog");
  if (prog) pick({ name: row.dataset.name, s: Number(prog.dataset.s) });
  else if (ev.target.closest(".name")) tune(row.dataset.name);
};
$("nowBtn").onclick = () => {
  const on = document.querySelector(".chan.on");
  $("guide").scrollTo({ left: 0, top: on ? Math.max(0, on.offsetTop - 60) : 0, behavior: "smooth" });
};
$("rerollBtn").onclick = () => {
  const p = el("p", "", "DEAL EVERY CHANNEL A NEW RANDOM SCHEDULE? THIS CHANGES WHAT'S ON THE TV NOW.");
  const make = (label, noCommercials) => {
    const b = el("button", "btn wide", label);
    b.onclick = async () => {
      closeSheet();
      if (await command("reroll", { noCommercials })) { pick(null); toast("NEW SCHEDULE!"); }
    };
    return b;
  };
  openSheet("NEW SCHEDULE", [p, make("WITH COMMERCIALS", false), make("NO COMMERCIALS", true)]);
};

// ── Remote ─────────────────────────────────────────────────────────────────

function renderPlayer() {
  const s = state, video = s.playing && !s.live;
  setText("plModule", s.module || "240-MP");
  setText("plTag", !s.playing ? "" : s.live ? "LIVE" : s.paused ? "PAUSED" : "PLAYING");
  const ch = s.live && guide && guide.channels[s.channel];
  setText("plTitle", video ? s.title || "VIDEO"
                   : s.live ? (s.airing ? s.airing.title : "STAND BY") : "NOTHING PLAYING");
  setText("plShow", video ? s.show || "" : ch ? "CH " + (s.channel + 1) + "  " + ch.name : "");
  $("plSeek").hidden = !video;
  $("stopBtn").disabled = !s.playing;
  $("stopBtn").textContent = s.live ? "TV GUIDE" : "STOP";
  $("muteBtn").disabled = !s.playing;
  $("muteBtn").classList.toggle("on", !!s.muted && s.playing);
  if (!video) return;
  $("pauseBtn").textContent = s.paused ? "PLAY" : "PAUSE";
  $("seek").disabled = !(s.duration > 0);
  setText("plDur", duration(s.duration));
  if (!seeking) {
    $("seek").value = s.duration > 0 ? Math.round(s.position / s.duration * 1000) : 0;
    setText("plPos", duration(s.position));
  }
}
$("seek").oninput = () => {
  seeking = true;
  setText("plPos", duration($("seek").value / 1000 * state.duration));
};
$("seek").onchange = async () => {
  await command("seek", { ms: Math.round($("seek").value / 1000 * state.duration) });
  seeking = false;
};

// Remote buttons: a press sends once; holding one marked data-repeat keeps
// sending. One at a time, so a slow network never queues them up.
let held = null;
function release() { if (held) { clearTimeout(held.timer); held = null; } }
document.addEventListener("pointerdown", (ev) => {
  const b = ev.target.closest("[data-key]");
  if (!b || b.disabled) return;
  release();
  const h = held = { timer: 0 };
  const fire = async (wait) => {
    const ok = await command("key", { key: b.dataset.key });
    if (held === h && ok && "repeat" in b.dataset) h.timer = setTimeout(fire, wait, 110);
  };
  fire(400);
});
for (const type of ["pointerup", "pointercancel", "blur"]) window.addEventListener(type, release);
document.addEventListener("visibilitychange", release);
// Keyboard / screen reader presses arrive as a click with no pointer.
document.addEventListener("click", (ev) => {
  const b = ev.detail === 0 && ev.target.closest("[data-key]");
  if (b) command("key", { key: b.dataset.key });
});
document.addEventListener("contextmenu", (ev) => { if (ev.target.closest("button")) ev.preventDefault(); });

// ── Episodes ───────────────────────────────────────────────────────────────

async function showEpisodes() {
  let list;
  try { list = await api("episodes"); }
  catch (e) { if (e.status !== 401) toast("CAN'T GET THE EPISODES"); return; }
  if (!list.items || !list.items.length) { toast("NO EPISODE LIST"); return; }
  const rows = [];
  let season = null, current = null;
  for (const it of list.items) {
    if (it.s !== season) {
      season = it.s;
      rows.push(el("div", "season", season > 0 ? "SEASON " + season : "SPECIALS"));
    }
    const on = it.id === list.current;
    const b = el("button", "ep" + (on ? " on" : it.w ? " seen" : ""));
    b.append(el("b", "", String(it.e)), el("span", "grow", it.t), el("span", "small", on ? "PLAYING" : it.w ? "SEEN" : ""));
    b.onclick = async () => {
      closeSheet();
      if (!on && await command("episode", { id: it.id })) toast("STARTING " + it.t);
    };
    if (on) current = b;
    rows.push(b);
  }
  openSheet(list.show || "EPISODES", rows);
  if (current) current.scrollIntoView({ block: "center" });
}

let sheetFrom = null;
function openSheet(title, content) {
  sheetFrom = document.activeElement;
  $("sheetTitle").textContent = title;
  $("sheetBody").replaceChildren(...content);
  $("sheet").hidden = false;
  $("app").inert = true;
  $("sheetClose").focus();
  history.pushState({ sheet: true }, "");      // the phone's Back closes it
}
function hideSheet() {
  if ($("sheet").hidden) return;
  $("sheet").hidden = true;
  $("app").inert = false;
  if (sheetFrom) sheetFrom.focus();
}
function closeSheet() {
  hideSheet();
  if (history.state && history.state.sheet) history.back();
}
window.addEventListener("popstate", hideSheet);
$("sheetClose").onclick = closeSheet;
document.addEventListener("keydown", (ev) => { if (ev.key === "Escape") closeSheet(); });

// ── Tabs and start ─────────────────────────────────────────────────────────

function showTab(name) {
  for (const [tab, nav, id] of [["guideTab", "navGuide", "guide"], ["remoteTab", "navRemote", "remote"]]) {
    $(tab).hidden = id !== name;
    if (id === name) $(nav).setAttribute("aria-current", "page");
    else $(nav).removeAttribute("aria-current");
  }
}
$("navGuide").onclick = () => showTab("guide");
$("navRemote").onclick = () => showTab("remote");

async function start() {
  try {
    const hello = await api("hello");
    if (!hello.paired) { showPairing(); return; }
    $("pair").hidden = true;
    $("app").hidden = false;
    $("toast").hidden = true;
    poll();
  } catch (e) {
    toast("CAN'T REACH THE TV - TRYING AGAIN", true);
    setTimeout(start, 3000);
  }
}
showTab("guide");
start();
