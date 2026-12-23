// Draws the capsule's blocks into a container: the taskbar capsule uses it live, the
// settings page's preview (preview.html) without clicks or hover cards.
import { invoke, ringSVG, batteryLevel, tooltip, t, gauge, logoOnly, batterySVG, imageHTML } from "./common.js";
import { layoutItems, groups, deviceData, deviceCenter, deviceRingSVG, wantsNumber, aiNumber, letterOf, letterSVG, itemName } from "./bar.js";
import { BAR_KINDS, blockParts } from "./widgets.js";

/** The AI that most needs attention: least usable quota (0 when its weekly limit is spent). */
function mostUrgent(list) {
  const score = (q) => (q.ok ? gauge(q).effective ?? 101 : 102);
  return [...list].sort((a, b) => score(a) - score(b))[0];
}

/**
 * Fill `root` with the capsule(s). `opts`: { vertical, corner, expanded, live, onExpand }.
 * `live` wires clicks and hover cards (the real capsule); the preview leaves them out.
 * Returns whether the row is collapsed to one ring (corners).
 */
export function drawBar(root, state, opts = {}) {
  const ctx = { state, live: !!opts.live, vertical: !!opts.vertical, onExpand: opts.onExpand, battery: state.config.gauge_style === "battery" };
  const reading = (id) => state.quotas.find((q) => q.agent === id && q.installed);
  // Blocks that have something to show: AIs that are detected, devices that can be read
  // (this computer without a battery shows nothing, as before), logos always.
  const widget = (id) => (state.widgets?.items || []).find((w) => w.id === id && BAR_KINDS.includes(w.kind));
  const items = layoutItems(state).filter((i) =>
    i.kind === "ai" ? !!reading(i.id) : i.kind === "device" ? i.id !== "this" || !!state.battery : i.kind === "widget" ? !!widget(i.id) : true,
  );
  const ais = items.filter((i) => i.kind === "ai");
  const collapsed = !!opts.corner && !opts.expanded && ais.length > 1;
  root.replaceChildren();
  const pill = () => {
    const cap = document.createElement("div");
    cap.className = "cap surface";
    cap.setAttribute("role", "group");
    cap.setAttribute("aria-label", t("AI 用量"));
    root.append(cap);
    return cap;
  };

  if (!items.some((i) => i.kind !== "split")) {
    // Nothing to show yet: one brand ring that opens account linking.
    const b = item(ctx, "dw", null, state.refreshing && !state.quotas.length ? t("正在偵測 AI…") : t("DW Bar：點一下連結你的 AI 帳號"));
    if (ctx.live) b.addEventListener("click", () => invoke("show_settings", { page: "agents" }));
    pill().append(b);
  } else if (collapsed) {
    const q = mostUrgent(ais.map((i) => reading(i.id)));
    pill().append(aiItem(ctx, ais.find((i) => i.id === q.agent), q, true));
  } else {
    let n = 0;
    for (const group of groups(items)) {
      const cap = pill();
      group.forEach((it, i) => {
        let el;
        if (it.kind === "ai") el = aiItem(ctx, it, reading(it.id));
        else if (it.kind === "device") el = deviceItem(ctx, it);
        else if (it.kind === "widget") el = widgetItem(ctx, it, widget(it.id));
        else if (it.kind === "divider") el = dividerItem();
        else el = logoItem(ctx, it);
        // A hairline sets the device blocks off from what follows them (unless a divider does).
        if (it.kind === "device" && group[i + 1] && !["device", "divider"].includes(group[i + 1].kind)) el.classList.add("pc");
        if (opts.corner) el.style.animationDelay = `${n++ * 40}ms`;
        cap.append(el);
      });
    }
  }
  return collapsed;
}

function text(cls, value) {
  const s = document.createElement("span");
  s.className = cls;
  s.textContent = value;
  return s;
}

function pct(value, lv) {
  const p = text(`pct lv-${lv}`, "");
  p.innerHTML = `${Math.round(value)}<small>%</small>`;
  return p;
}

/** The block's own text after it. */
function addLabel(ctx, el, it) {
  if (it.label && !ctx.vertical) el.append(text("tag", it.label));
}

/** One AI's block: ring (or battery / logo only), the number, the label. */
function aiItem(ctx, it, q, collapsed = false) {
  const more = collapsed ? `\n${t("（點一下展開全部）")}` : "";
  const opts = { icon: it.icon, image: it.image, number: it.number };
  const el = item(ctx, q.agent, q, tooltip(q) + more, opts, it.ring);
  if (!q.ok) el.classList.add("off");
  if (q.ok && !q.windows.length && q.balance) {
    // Balance-only AIs (DeepSeek API) have no rings to fill; show the balance itself.
    if (!ctx.vertical && it.number !== "off") el.append(text("pct", q.balance));
  } else if (wantsNumber(it, ctx.state.config.show_percent) && q.ok && !ctx.vertical && (!ctx.battery || !it.ring)) {
    const n = aiNumber(it, q);
    if (n) el.append(pct(n.value, n.level));
  }
  addLabel(ctx, el, it);
  if (ctx.live) {
    el.addEventListener("click", () => {
      invoke("hide_tip").catch(() => {});
      if (collapsed) ctx.onExpand?.();
      else invoke("open_panel", { agent: q.agent });
    });
  }
  return el;
}

// Hover card: a separate DW Bar window shows the usage of the ring under the pointer.
let tipTimer = 0;
function hoverOn(el, agent) {
  el.addEventListener("pointerenter", () => {
    clearTimeout(tipTimer);
    const r = el.querySelector(".ring").getBoundingClientRect();
    invoke("show_tip", { agent, left: r.left, top: r.top, width: r.width, height: r.height }).catch(() => {});
  });
  el.addEventListener("pointerleave", () => {
    clearTimeout(tipTimer);
    tipTimer = setTimeout(() => invoke("hide_tip").catch(() => {}), 120);
  });
}

function item(ctx, agent, reading, title, opts, ringOn = true) {
  const b = document.createElement("button");
  b.className = "item";
  b.setAttribute("aria-label", title.split("\n").join("，"));
  if (ctx.live && agent !== "dw") hoverOn(b, agent);
  if (!ctx.live) b.title = title;
  const ring = document.createElement("span");
  const gaugeable = agent !== "dw" && reading && (reading.windows?.length || !reading.ok);
  // Battery style: the AI's logo, then a battery (except for the DW Bar placeholder).
  const battery = ctx.battery && ringOn && gaugeable;
  const mini = battery || (!ringOn && agent !== "dw");
  ring.className = mini ? "ring mini" : "ring";
  ring.innerHTML = mini ? logoOnly(agent, opts) : ringSVG(agent, reading, opts);
  b.append(ring);
  if (battery) {
    const bat = document.createElement("span");
    bat.className = "battery";
    const number = wantsNumber(opts || { number: "follow" }, ctx.state.config.show_percent) && reading.ok;
    bat.innerHTML = batterySVG(reading, { number });
    b.append(bat);
  }
  return b;
}

/** A device's battery: this computer or a Bluetooth device. */
function deviceItem(ctx, it) {
  const { state } = ctx;
  const data = deviceData(it, state);
  const name = it.label || itemName(it, state);
  const b = document.createElement("button");
  b.className = "item dev";
  const label = data
    ? (it.id === "this" && !it.label ? t("電腦電量 {n}%", { n: data.percent }) : t("{name} 電量 {n}%", { name, n: data.percent })) +
      (data.charging ? ` · ${t("充電中")}` : "") +
      (data.low_power ? ` · ${t("省電模式")}` : "")
    : `${name} · ${t("未連線")}`;
  b.setAttribute("aria-label", label);
  b.title = label;
  if (!data) b.classList.add("off");
  const charging = !!data?.charging && it.charging;
  const mini = ctx.battery && it.ring;
  const center = deviceCenter(it, data, name, charging, mini || !it.ring);
  const ring = document.createElement("span");
  const showNum = data && wantsNumber(it, state.config.show_percent);
  const lv = batteryLevel(data);
  if (mini) {
    ring.className = "ring mini";
    ring.innerHTML = deviceRingSVG(null, center, false);
    b.append(ring);
    const bat = document.createElement("span");
    bat.className = "battery";
    const reading = { ok: !!data, windows: [{ period: "five_hour", used_percent: 100 - (data?.percent ?? 0) }] };
    bat.innerHTML = batterySVG(reading, { number: !!showNum, lv: data?.low_power ? lv : "" });
    b.append(bat);
  } else {
    ring.className = it.ring ? "ring" : "ring mini";
    ring.innerHTML = deviceRingSVG(data?.percent ?? null, center, it.ring, lv);
    b.append(ring);
    if (showNum && !ctx.vertical) {
      const n = pct(data.percent, lv);
      if (!it.ring) n.classList.add("alone"); // no ring beside it: the number carries the colour
      b.append(n);
    }
  }
  addLabel(ctx, b, it);
  if (ctx.live) b.addEventListener("click", () => invoke("show_settings", { page: "bar" }).catch(() => {}));
  return b;
}

/** A picture-only block: the DW Bar logo, your own picture, or a letter. */
function logoItem(ctx, it) {
  const b = document.createElement("button");
  b.className = "item logo-item";
  const name = it.label || "DW Bar";
  b.setAttribute("aria-label", name);
  b.title = name;
  const ring = document.createElement("span");
  ring.className = "ring mini";
  if (it.icon === "custom" && it.image) ring.innerHTML = `<svg viewBox="0 0 100 100" aria-hidden="true"></svg>${imageHTML(it.image)}`;
  else if (it.icon === "letter") ring.innerHTML = `<svg viewBox="0 0 100 100" aria-hidden="true"><circle class="mini-bg" cx="50" cy="50" r="50"/>${letterSVG(letterOf(it.label || "DW"))}</svg>`;
  else ring.innerHTML = logoOnly("dw");
  if (it.icon !== "none") b.append(ring);
  addLabel(ctx, b, it);
  if (ctx.live) b.addEventListener("click", () => invoke("open_panel", { agent: null }).catch(() => {}));
  return b;
}

/** 分隔線 ｜: a thin line inside the capsule (2.0.3). */
function dividerItem() {
  const d = document.createElement("span");
  d.className = "item divider";
  d.setAttribute("aria-hidden", "true");
  return d;
}

/**
 * A 小工具 block (2.0.3): countdown (calendar + "名稱 23 天"), clock (first zone), progress
 * (ring + %), pomodoro (tomato + mm:ss) or code (QR glyph + name).
 * Clicks: code / countdown / clock / progress open the panel's popover; pomodoro starts / pauses.
 */
function widgetItem(ctx, it, w) {
  const parts = blockParts(w, ctx.state);
  const b = document.createElement("button");
  b.className = `item wdg wdg-${w.kind}`;
  b.setAttribute("aria-label", parts.title.split("\n").join("，"));
  b.title = parts.title;
  if (parts.done) b.classList.add("flash");
  const g = document.createElement("span");
  g.className = parts.ring ? "wicon ring-w" : "wicon";
  g.innerHTML = parts.ring || parts.glyph;
  b.append(g);
  const label = it.label || parts.text;
  if (label && !ctx.vertical) {
    const s = text("wtext", label);
    if (parts.time && !it.label) {
      // The capsule page ticks this every second (capsule.js).
      s.classList.add("wtime");
      s.dataset.end = String(parts.time);
    }
    b.append(s);
  }
  if (ctx.live) {
    b.addEventListener("click", () => {
      invoke("hide_tip").catch(() => {});
      if (w.kind === "pomodoro") invoke("pomodoro_action", { id: w.id, action: "toggle" }).catch(() => {});
      else invoke("open_panel", { agent: null, widget: w.id }).catch(() => {});
    });
  }
  return b;
}
