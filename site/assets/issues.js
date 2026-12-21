// Public issue list: reads /api/issues, which only returns issues the developer made public
// (✗ being worked on, ✓ fixed). Text from the API is put in with textContent, never as HTML.
const main = document.querySelector('main[data-lang]');
const LANG = ['en', 'zh-Hans'].includes(main?.dataset.lang) ? main.dataset.lang : 'zh-Hant';
const T = {
  'zh-Hant': {
    seen: '✗ 處理中', fixed: '✓ 已解決', times: (n) => `${n} 次回報`, version: (v) => `最新回報版本 ${v}`,
    last: (d) => `最後一次 ${d}`, empty: '目前沒有公開的問題。', error: '暫時讀不到問題列表，請稍後再試。', locale: 'zh-TW',
  },
  'zh-Hans': {
    seen: '✗ 处理中', fixed: '✓ 已解决', times: (n) => `${n} 次反馈`, version: (v) => `最新反馈版本 ${v}`,
    last: (d) => `最后一次 ${d}`, empty: '目前没有公开的问题。', error: '暂时读不到问题列表，请稍后再试。', locale: 'zh-CN',
  },
  en: {
    seen: '✗ In progress', fixed: '✓ Fixed', times: (n) => (n === 1 ? '1 report' : `${n} reports`), version: (v) => `latest report on ${v}`,
    last: (d) => `last seen ${d}`, empty: 'No public issues right now.', error: 'Couldn’t load the list. Please try again later.', locale: 'en-US',
  },
}[LANG];

const box = document.getElementById('issues');
let issues = [];
let filter = 'all';

const el = (tag, cls, text) => {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
};

function render() {
  box.replaceChildren();
  const rows = issues.filter((i) => filter === 'all' || i.status === filter);
  if (!rows.length) {
    box.append(el('p', 'issues-empty', T.empty));
    return;
  }
  const date = new Intl.DateTimeFormat(T.locale, { dateStyle: 'medium' });
  for (const i of rows) {
    const status = i.status === 'fixed' ? 'fixed' : 'seen';
    const row = el('article', `issue ${status}`);
    row.append(el('span', `issue-status ${status}`, T[status]));
    const body = el('div', 'issue-body');
    body.append(el('h2', 'issue-title', i.title?.[LANG] ?? i.title?.['zh-Hant'] ?? ''));
    body.append(el('p', 'issue-meta', [T.times(i.count), T.version(i.version), T.last(date.format(new Date(i.lastAt)))].join('・')));
    row.append(body);
    box.append(row);
  }
}

document.querySelector('.issues-filter')?.addEventListener('click', (e) => {
  const b = e.target.closest('button');
  if (!b) return;
  filter = b.dataset.f;
  for (const x of document.querySelectorAll('.issues-filter button')) x.classList.toggle('on', x === b);
  render();
});

(async () => {
  try {
    const res = await fetch('/api/issues');
    if (!res.ok) throw new Error(String(res.status));
    issues = await res.json();
    render();
  } catch {
    box.replaceChildren(el('p', 'issues-empty', T.error));
  }
})();
