// 回報問題: asks whether to report a problem DW Bar ran into (or takes a report by hand),
// with an optional description and, only when ticked, the DW Bar account's email.
import { $, invoke, listen, t, setLang, localizePage, applyTheme } from "./common.js";

let id = 0;
let sending = false;

function toast(text) {
  const el = $("#toast");
  el.textContent = text;
  el.classList.add("on");
  clearTimeout(toast.t);
  toast.t = setTimeout(() => el.classList.remove("on"), 2200);
}

async function load(want) {
  const p = await invoke("report_pending", { id: want });
  id = p.id;
  const manual = id === 0;
  $("#form").hidden = false;
  $("#rpDone").hidden = true;
  $("#rpTitle").textContent = manual ? t("回報問題") : t("要回報這個問題嗎？");
  $("#rpSub").textContent = manual
    ? t("說說發生了什麼事，會連同最近的紀錄一起傳給開發者。")
    : t("DW Bar 遇到了問題。回報會把問題和最近的紀錄傳給開發者。");
  $("#rpMsg").hidden = !p.message;
  $("#rpMsg").textContent = p.message || "";
  $("#rpNo").textContent = manual ? t("取消") : t("不用");
  $("#rpEmailRow").hidden = !p.email;
  $("#rpEmail").checked = false;
  $("#rpEmailText").textContent = p.email ? t("附上我的帳號 email（{email}），方便回覆我", { email: p.email }) : "";
  $("#rpDesc").value = "";
  $("#rpDesc").focus();
}

$("#rpSend").addEventListener("click", async () => {
  if (sending) return;
  sending = true;
  $("#rpSend").disabled = true;
  try {
    await invoke("report_send", { id, description: $("#rpDesc").value, withEmail: $("#rpEmail").checked });
    $("#form").hidden = true;
    $("#rpDone").hidden = false;
    setTimeout(() => invoke("close_report"), 1600);
  } catch {
    toast(t("送不出去，請檢查網路後再試一次。"));
  } finally {
    sending = false;
    $("#rpSend").disabled = false;
  }
});

$("#rpNo").addEventListener("click", async () => {
  await invoke("report_dismiss", { id });
  invoke("close_report");
});

listen("report-open", (e) => load(Number(e.payload) || 0));

invoke("get_state").then((s) => {
  setLang(s.config.language);
  localizePage();
  applyTheme(s.config.theme);
  load(Number(location.hash.slice(1)) || 0);
});
