import { $, invoke, listen, applyTheme, resetText, untilText, resetPassed, t, tb, setLang, gauge, quotaBars, bigNumber, windowLabel, fromText } from "./common.js";
import { applyMaterial } from "./material.js";

let state = null;
let agent = null;
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

let shownHeight = 0;
/**
 * `tick`: a timer re-render. Resizing also shows the tip window, so a tick only resizes
 * when the card grew (the width is fixed); otherwise a hidden tip stays hidden.
 */
function render({ tick = false } = {}) {
  if (!state || !agent) return;
  setLang(state.config.language);
  applyTheme(state.config.theme);
  applyMaterial(state.config.material, { theme: state.config.theme, blur: true, platform: state.platform, round: state.round_corners });
  const q = state.quotas.find((x) => x.agent === agent);
  if (!q) return;
  const pos = state.config.position || "taskbar";
  const corner = ["tl", "tr", "bl", "br"].includes(pos);
  // Name + plan + one big number, the 額度條, then reset times, balance and the click hint.
  const big = bigNumber(q);
  const num = big ? `<span class="grow"></span><b class="bignum${big.blocked ? " off" : ""}">${big.value}<small>%</small></b>` : "";
  const head = `<div class="tip-head"><b>${esc(q.name)}</b><small>${esc(q.plan || q.account || "")}</small>${num}</div>`;
  let rows = "";
  const meta = [];
  if (q.ok && q.windows.length) {
    if (q.device) rows = `<div class="tip-note">${esc(fromText(q))}</div>`;
    rows += quotaBars(q);
    for (const w of q.windows) {
      const when = resetPassed(w) ? t("已重置") : w.resets_at ? t("{left}後重置", { left: untilText(w.resets_at) }) : "";
      if (when) meta.push(`<span>${esc(windowLabel(w))} · ${esc(when)}</span>`);
    }
  } else if (!q.ok) {
    rows = `<div class="tip-note">${esc(tb(q.notice) || t("沒有資料"))}</div>`;
  }
  meta.push(`<span>${t("餘額")} <b>${esc(tb(q.balance) || "—")}</b></span>`);
  const next = q.windows?.filter((w) => w.resets_at && !resetPassed(w)).sort((a, b) => a.resets_at - b.resets_at)[0];
  const blocked = q.ok && gauge(q).blocked ? `<div class="tip-blocked">${esc(t("每週額度已用完，要等每週重置後才能再用"))}</div>` : "";
  const foot = [next ? t("下次重置 {time}", { time: resetText(next.resets_at) }) : "", corner ? t("點擊展開全部 AI") : t("點擊開啟面板")]
    .filter(Boolean)
    .join(" · ");
  $("#card").innerHTML = `${head}${blocked}${rows}<div class="tip-meta">${meta.join("")}</div><div class="tip-foot">${foot}</div>`;
  requestAnimationFrame(() => {
    const wrap = $("#wrap");
    const width = Math.ceil(wrap.offsetWidth);
    const height = Math.ceil(wrap.offsetHeight);
    if (tick && height <= shownHeight) return;
    shownHeight = height;
    invoke("tip_resize", { width, height });
  });
}

listen("state", (e) => {
  state = e.payload;
  render();
});
listen("tip", async (e) => {
  agent = e.payload;
  if (!state) state = await invoke("get_state");
  // Replay the entry animation for each new ring.
  const card = $("#card");
  card.style.animation = "none";
  void card.offsetWidth;
  card.style.animation = "";
  render();
});
invoke("get_state").then((s) => (state = s));
// Keep the countdowns (and windows whose reset has passed) current while the card is up.
setInterval(() => render({ tick: true }), 30000);
