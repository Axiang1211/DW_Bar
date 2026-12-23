// AirPods pop-up (2.0.4, Windows): slides up above the taskbar when AirPods connect, with the
// pair, the case and their batteries, drawn for the exact model (art: src/podsart.js).
// Closes itself after a few seconds; the pointer on the card holds it; × closes it at once.
import { $, invoke, listen, setLang, localizePage, level, t } from "./common.js";
import { DEFS, ART } from "./podsart.js";

const SHOW_MS = 6500;
const card = $("#card");
const stage = $("#stage");
let current = null;
let timerStart = 0;
let timerLeft = SHOW_MS;
let timer = 0;
let hovering = false;
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

/** The art set for a model key from the app ("unknown" draws the plain AirPods 4 shape). */
const artFor = (model) => ART[model] || { ...ART.airpods4, accent: "#8C7CF0", accent2: "#F8A628", flair: "glow", title: "AirPods" };

/** The same steps as every other battery (`level` in common.js). */
const levelColor = (v) => ({ ok: "#2FB86E", warn: "#F8A628", crit: "#EE5A47" })[level(v)];

/** One ring with its number and label; `value` null shows "—". */
function ring(cx, value, charging, label) {
  const r = 19;
  const c = 2 * Math.PI * r;
  const cy = 244;
  const has = value != null;
  const bolt = charging
    ? `<path transform="translate(${cx - (label.length * 11.5) / 2 - 10} ${cy + r + 14}) scale(0.95)" d="M 1.5 -7 L -4.5 1 L -0.6 1 L -1.8 7 L 4.5 -1.2 L 0.6 -1.2 Z" fill="#2FB86E"/>`
    : "";
  return `<g class="meter">
    <circle cx="${cx}" cy="${cy}" r="${r}" fill="none" stroke="#3A3070" stroke-width="4.5"/>
    <circle class="ring-v" data-v="${has ? value : 0}" cx="${cx}" cy="${cy}" r="${r}" fill="none" stroke="${has ? levelColor(value) : "#3A3070"}" stroke-width="4.5" stroke-linecap="round" stroke-dasharray="0 ${c.toFixed(1)}" transform="rotate(-90 ${cx} ${cy})"/>
    <text class="num" data-v="${has ? value : ""}" x="${cx}" y="${cy + 4.6}" text-anchor="middle" font-size="${has && value >= 100 ? 11 : 12.5}" font-weight="700" fill="#F3F1FF">${has ? "0%" : "—"}</text>
    <text x="${cx + (charging ? 8 : 0)}" y="${cy + r + 18}" text-anchor="middle" font-size="11.5" fill="#CFC9EC">${esc(label)}</text>
    ${bolt}
  </g>`;
}

function render(p, { animate }) {
  const art = artFor(p.model);
  document.documentElement.style.setProperty("--accent", art.accent);
  document.documentElement.style.setProperty("--accent2", art.accent2);
  $("#name").textContent = p.name || art.title;
  $("#sub").textContent = p.demo ? `${t("已連線")} · ${t("預覽")}` : t("已連線");

  const rings = [];
  const r = art.rings;
  if (r.single != null) {
    // AirPods Max: one battery.
    const v = [p.left, p.right].filter((x) => x != null);
    rings.push(ring(r.single, v.length ? Math.min(...v) : p.single, p.left_charging || p.right_charging, t("電量")));
  } else if (p.left == null && p.right == null && p.single != null) {
    // Nothing heard from the earbuds themselves: the one level Windows knows, for the pair.
    rings.push(ring(r.pair, p.single, false, t("耳機")));
    rings.push(ring(r.case, p.case, p.case_charging, t("充電盒")));
  } else {
    rings.push(ring(r.left, p.left, p.left_charging, t("左耳")));
    rings.push(ring(r.right, p.right, p.right_charging, t("右耳")));
    rings.push(ring(r.case, p.case, p.case_charging, t("充電盒")));
  }

  stage.innerHTML = `${DEFS}
    <defs><radialGradient id="accBg" cx="0.5" cy="0.5" r="0.5"><stop offset="0" stop-color="${art.accent}" stop-opacity="0.42"/><stop offset="1" stop-color="${art.accent}" stop-opacity="0"/></radialGradient></defs>
    <ellipse class="glow-bg" cx="210" cy="158" rx="175" ry="68" fill="url(#accBg)"/>
    <g class="fx fx-${art.flair}"><g class="fx-inner">${art.flairSvg}</g></g>
    <g class="buds">${art.buds}</g>
    <g class="case">${art.case}</g>
    <g font-family="inherit">${rings.join("")}</g>`;

  if (animate) {
    card.classList.remove("in", "out");
    void card.offsetWidth; // restart the animation
    card.classList.add("in");
  } else {
    stage.querySelectorAll(".buds, .case, .fx, .meter, .glow-bg").forEach((el) => (el.style.animation = "none", el.style.opacity = "1", el.style.transform = "none"));
  }
  setTimeout(() => fillRings(), animate ? 520 : 0);
}

/** Turn every ring to its level and count its number up. */
function fillRings() {
  const c = 2 * Math.PI * 19;
  stage.querySelectorAll(".ring-v").forEach((el) => {
    const v = Number(el.dataset.v) || 0;
    el.setAttribute("stroke-dasharray", `${((c * v) / 100).toFixed(1)} ${c.toFixed(1)}`);
  });
  const nums = [...stage.querySelectorAll(".num")].filter((n) => n.dataset.v !== "");
  const start = performance.now();
  const step = (now) => {
    const k = Math.min(1, (now - start) / 950);
    const e = 1 - Math.pow(1 - k, 3);
    nums.forEach((n) => (n.textContent = `${Math.round(Number(n.dataset.v) * e)}%`));
    if (k < 1) requestAnimationFrame(step);
  };
  requestAnimationFrame(step);
}

// ── the countdown: paused while the pointer is on the card ──
function startTimer(ms) {
  clearTimeout(timer);
  timerLeft = ms;
  timerStart = performance.now();
  const bar = $("#timer");
  bar.style.transition = "none";
  bar.style.transform = `scaleX(${ms / SHOW_MS})`;
  void bar.offsetWidth;
  bar.style.transition = `transform ${ms}ms linear`;
  bar.style.transform = "scaleX(0)";
  timer = setTimeout(close, ms);
}
function pauseTimer() {
  clearTimeout(timer);
  timerLeft = Math.max(800, timerLeft - (performance.now() - timerStart));
  const bar = $("#timer");
  const now = getComputedStyle(bar).transform;
  bar.style.transition = "none";
  bar.style.transform = now;
}
card.addEventListener("mouseenter", () => {
  hovering = true;
  pauseTimer();
});
card.addEventListener("mouseleave", () => {
  hovering = false;
  if (current) startTimer(timerLeft);
});

function close() {
  clearTimeout(timer);
  if (!current) return;
  current = null;
  card.classList.remove("in");
  card.classList.add("out");
  setTimeout(() => invoke("pods_hide"), 400);
}
$("#close").addEventListener("click", close);

async function open(p) {
  if (!p) return;
  const fresh = !current || current.seq !== p.seq;
  current = p;
  render(p, { animate: fresh });
  if (fresh) {
    await invoke("pods_show", { width: 480, height: 350 });
    if (!hovering) startTimer(SHOW_MS);
  }
}

(async () => {
  try {
    const state = await invoke("get_state");
    setLang(state?.config?.language);
  } catch {
    /* default language */
  }
  localizePage();
  await listen("pods", (e) => open(e.payload));
  // Better numbers for the card on screen: redraw without a new entrance.
  await listen("pods-update", (e) => {
    if (current && e.payload?.seq === current.seq) {
      current = e.payload;
      render(e.payload, { animate: false });
    }
  });
  open(await invoke("pods_get"));
})();
