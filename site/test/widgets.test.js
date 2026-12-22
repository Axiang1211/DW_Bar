import assert from 'node:assert/strict';
import { test } from 'node:test';
import { DatabaseSync } from 'node:sqlite';
import { DAY_MS, accountIdFor } from '../server/account-core.js';
import { AccountStore } from '../server/account-store.js';
import { WIDGETS_PUT_GAP_MS, emptyDoc, mergeWidgets, parseDoc, parseWidgetsPut } from '../server/widgets-core.js';

const NOW = 1_766_300_000_000;
const put = (doc) => parseWidgetsPut(JSON.stringify({ doc }));
const w = (id, extra = {}) => ({ id, kind: 'countdown', name: id, group: '', order: 0, updated: NOW, ...extra });
const doc = (items = [], deleted = [], groups = []) => ({ v: 1, groups, items, deleted });
const ids = (d) => d.items.map((x) => x.id);

/* ---------------- validation ---------------- */

test('parse: bad JSON and bad shapes are bad_request', () => {
  assert.deepEqual(parseWidgetsPut('{'), { ok: false, error: 'bad_request' });
  assert.deepEqual(parseWidgetsPut('[]'), { ok: false, error: 'bad_request' });
  assert.deepEqual(parseWidgetsPut('{}'), { ok: false, error: 'bad_request' }, 'doc is required');
  assert.equal(put({ v: 2, items: [] }).ok, false, 'unknown version');
  assert.equal(put({ items: {} }).ok, false);
  assert.deepEqual(put({}).doc, emptyDoc(), 'missing lists are empty');
});

test('parse: size and count limits are too_large', () => {
  assert.deepEqual(parseWidgetsPut(' '.repeat(64 * 1024 + 1)), { ok: false, error: 'too_large' });
  const many = Array.from({ length: 201 }, (_, i) => w(`w_${i}`));
  assert.deepEqual(put(doc(many)), { ok: false, error: 'too_large' });
  assert.equal(put(doc(many.slice(0, 200))).ok, true);
  const groups = Array.from({ length: 31 }, (_, i) => ({ id: `g_${i}`, name: 'x', updated: NOW }));
  assert.deepEqual(put(doc([], [], groups)), { ok: false, error: 'too_large' });
});

test('parse: bad ids and kinds dropped, local items dropped, duplicates folded', () => {
  const r = put(doc([w('ok_1'), w('bad id'), w('x'.repeat(41)), { ...w('w_nokind'), kind: 5 }, w('w_local', { local: true }), w('w_dup', { updated: 1 }), w('w_dup', { updated: 2, name: 'newer' })]));
  assert.equal(r.ok, true);
  assert.deepEqual(ids(r.doc), ['ok_1', 'w_dup']);
  assert.equal(r.doc.items[1].name, 'newer');
});

test('parse: strings trimmed, numbers clamped, unknown fields and kinds kept', () => {
  const r = put(
    doc([
      w('w_a', { name: `  ${'名'.repeat(80)}  `, group: 'bad group', order: 'x', updated: -5, extra: { keep: true } }),
      { id: 'w_p', kind: 'pomodoro', updated: NOW, work: 500, short: 0, long: 15.6, rounds: 99, theme: 'dark' },
      { id: 'w_c', kind: 'code', updated: NOW, format: 'qr', content: `BEGIN:VCARD\r\n${'x'.repeat(2000)}`, fields: { big: 'y'.repeat(3000) } },
      { id: 'w_k', kind: 'clock', updated: NOW, zones: [{ tz: 'Asia/Kuala_Lumpur', label: '檳城' }, 1, { tz: 'UTC' }, { tz: 'A' }, { tz: 'B' }, { tz: 'C' }], h24: 'yes' },
      { id: 'w_m', kind: 'mix', updated: NOW, entries: Array.from({ length: 12 }, () => ({ type: 'divider' })) },
      { id: 'w_future', kind: 'weather', updated: NOW, city: 'Penang', anything: [1, 2] },
    ]),
  );
  assert.equal(r.ok, true);
  const by = Object.fromEntries(r.doc.items.map((x) => [x.id, x]));
  assert.equal(by.w_a.name.length, 60);
  assert.equal(by.w_a.group, '');
  assert.equal(by.w_a.order, 0);
  assert.equal(by.w_a.updated, 0);
  assert.deepEqual(by.w_a.extra, { keep: true });
  assert.deepEqual([by.w_p.work, by.w_p.short, by.w_p.long, by.w_p.rounds, by.w_p.theme], [180, 1, 16, 12, 'dark']);
  assert.equal(by.w_c.content.length, 1000);
  assert.ok(by.w_c.content.startsWith('BEGIN:VCARD\r\n'), 'line breaks kept in content');
  assert.deepEqual(by.w_c.fields, {}, 'fields over 2 KB dropped');
  assert.equal(by.w_k.zones.length, 4);
  assert.equal(by.w_k.h24, undefined);
  assert.equal(by.w_m.entries.length, 8);
  assert.deepEqual(by.w_future, { id: 'w_future', kind: 'weather', name: '', group: '', order: 0, updated: NOW, city: 'Penang', anything: [1, 2] });
});

/* ---------------- merge ---------------- */

test('merge: union by id, the newer edit wins, a tie keeps the server copy', () => {
  const server = doc([w('w_a', { name: 'server', updated: 10 }), w('w_b', { name: 'server', updated: 30 }), w('w_s')]);
  const incoming = doc([w('w_a', { name: 'phone', updated: 20 }), w('w_b', { name: 'phone', updated: 30 }), w('w_i')]);
  const m = mergeWidgets(server, incoming, NOW);
  assert.deepEqual(ids(m), ['w_a', 'w_b', 'w_i', 'w_s']);
  assert.equal(m.items[0].name, 'phone', 'edit wins');
  assert.equal(m.items[1].name, 'server', 'tie keeps server');
});

test('merge: a tombstone beats an older (or equal) edit; a newer edit beats the tombstone', () => {
  const server = doc([w('w_old', { updated: NOW - 1000 }), w('w_eq', { updated: NOW }), w('w_new', { updated: NOW + 1000 })]);
  const incoming = doc([], [{ id: 'w_old', at: NOW }, { id: 'w_eq', at: NOW }, { id: 'w_new', at: NOW }]);
  const m = mergeWidgets(server, incoming, NOW);
  assert.deepEqual(ids(m), ['w_new']);
  assert.deepEqual(m.deleted, [{ id: 'w_eq', at: NOW }, { id: 'w_old', at: NOW }], 'tombstone of the surviving item dropped');
  // tombstones union with the larger `at`
  const t = mergeWidgets(doc([], [{ id: 'w_x', at: 5 }]), doc([], [{ id: 'w_x', at: 9 }]), 9);
  assert.deepEqual(t.deleted, [{ id: 'w_x', at: 9 }]);
});

test('merge: groups follow the same rules', () => {
  const g = (id, updated, name = id) => ({ id, name, updated: NOW + updated });
  const m = mergeWidgets(doc([], [], [g('g_a', 10, 'old'), g('g_b', 10)]), doc([], [{ id: 'g_b', at: NOW + 10 }], [g('g_a', 11, 'new'), g('g_c', 5)]), NOW);
  assert.deepEqual(m.groups.map((x) => [x.id, x.name]), [['g_a', 'new'], ['g_c', 'g_c']]);
  assert.deepEqual(m.deleted, [{ id: 'g_b', at: NOW + 10 }]);
});

test('merge: local items dropped on the server, kept for clients', () => {
  const local = doc([w('w_l', { local: true }), w('w_s')]);
  assert.deepEqual(ids(mergeWidgets(null, local, NOW)), ['w_s']);
  assert.deepEqual(ids(mergeWidgets(doc([w('w_r')]), local, NOW, { keepLocal: true })), ['w_l', 'w_r', 'w_s']);
});

test('merge: tombstones older than 30 days are dropped', () => {
  const old = { id: 'w_old', at: NOW - 30 * DAY_MS - 1 };
  const edge = { id: 'w_edge', at: NOW - 30 * DAY_MS };
  const m = mergeWidgets(doc([], [old, edge]), emptyDoc(), NOW);
  assert.deepEqual(m.deleted, [edge]);
});

test('merge: sorted by order, then id; unknown kinds pass through', () => {
  const m = mergeWidgets(doc([w('w_c', { order: 2 }), w('w_b', { order: 1.5 })]), doc([w('w_a', { order: 2 }), { id: 'w_z', kind: 'weather', order: -1, updated: NOW, city: 'Penang' }]), NOW);
  assert.deepEqual(ids(m), ['w_z', 'w_b', 'w_a', 'w_c']);
  assert.equal(m.items[0].city, 'Penang');
});

test('merge is the same from either side when nothing ties', () => {
  const a = parseDoc(doc([w('w_a', { updated: 1 }), w('w_b', { updated: 5 })], [{ id: 'w_c', at: 3 }])).doc;
  const b = parseDoc(doc([w('w_a', { updated: 2 }), w('w_c', { updated: 2 })], [{ id: 'w_b', at: 4 }])).doc;
  assert.deepEqual(mergeWidgets(a, b, NOW), mergeWidgets(b, a, NOW));
});

/* ---------------- store ---------------- */

function memorySql() {
  const db = new DatabaseSync(':memory:');
  return {
    exec(query, ...params) {
      if (!params.length && query.trim().split(';').filter((s) => s.trim()).length > 1) {
        db.exec(query);
        return { toArray: () => [] };
      }
      const rows = db.prepare(query).all(...params);
      return { toArray: () => rows.map((r) => ({ ...r })) };
    },
  };
}

async function fresh() {
  const email = 'someone@example.com';
  const id = await accountIdFor(email);
  const db = new AccountStore(memorySql());
  db.signIn({ id, email, provider: 'google' }, NOW);
  return db;
}

test('store: empty, PUT merges, rate limit per device, deleteAll wipes', async () => {
  const db = await fresh();
  assert.deepEqual(db.widgetsGet(NOW), { doc: emptyDoc(), updated: 0 });

  const a = db.widgetsPut('mac-mini-01', put(doc([w('w_a')])).doc, NOW);
  assert.equal(a.ok, true);
  assert.equal(a.updated, NOW);
  assert.deepEqual(db.widgetsPut('mac-mini-01', put(doc([w('w_b')])).doc, NOW + 500), { ok: false, error: 'rate', retryAfter: 2 });

  // another device right away is fine; its copy merges with the stored one
  const b = db.widgetsPut('iphone-0001', put(doc([w('w_b')])).doc, NOW + 600);
  assert.deepEqual(ids(b.doc), ['w_a', 'w_b']);
  assert.equal(b.updated, NOW + 600);

  // an unchanged document keeps its `updated`
  const same = db.widgetsPut('mac-mini-01', put(doc([w('w_a')])).doc, NOW + WIDGETS_PUT_GAP_MS);
  assert.equal(same.updated, NOW + 600);
  assert.deepEqual(db.widgetsGet(NOW + 3000), { doc: b.doc, updated: NOW + 600 });

  // a delete from one device removes it for everyone
  db.widgetsPut('iphone-0001', put(doc([], [{ id: 'w_a', at: NOW + 1 }])).doc, NOW + 5000);
  const got = db.widgetsGet(NOW + 6000);
  assert.deepEqual(ids(got.doc), ['w_b']);
  assert.deepEqual(got.doc.deleted, [{ id: 'w_a', at: NOW + 1 }]);
  assert.deepEqual(db.widgetsGet(NOW + 31 * DAY_MS).doc.deleted, [], 'expired tombstones not served');

  db.deleteAll();
  assert.deepEqual(db.widgetsGet(NOW), { doc: emptyDoc(), updated: 0 });
  assert.equal(db.widgetsPut('iphone-0001', emptyDoc(), NOW + 5100).ok, true, 'rate limit gone too');
});

test('store: a merge past the limits is refused and nothing changes', async () => {
  const db = await fresh();
  const first = Array.from({ length: 150 }, (_, i) => w(`w_a${i}`));
  const second = Array.from({ length: 150 }, (_, i) => w(`w_b${i}`));
  assert.equal(db.widgetsPut('mac-mini-01', put(doc(first)).doc, NOW).ok, true);
  assert.deepEqual(db.widgetsPut('iphone-0001', put(doc(second)).doc, NOW), { ok: false, error: 'too_large' });
  assert.equal(db.widgetsGet(NOW).doc.items.length, 150);
});

test('parse: board cells are clamped and trimmed, unknown fields kept', () => {
  const cells = Array.from({ length: 20 }, (_, i) => ({ key: `c_${i}`, type: 'ai', agent: 'claude', w: 9, h: 0, x: -5, y: 99, zone: 7, label: 'x'.repeat(50), show_label: 'yes', beam: 1 }));
  const r = put(doc([w('w_b', { kind: 'board', cols: 12, cells: [...cells, 5] })]));
  assert.equal(r.ok, true);
  const b = r.doc.items[0];
  assert.equal(b.cols, 6);
  assert.equal(b.cells.length, 16);
  const c = b.cells[0];
  assert.deepEqual([c.w, c.h, c.x, c.y, c.zone], [6, 1, -1, 63, 3]);
  assert.equal(c.label.length, 30);
  assert.equal('show_label' in c, false, 'a non-boolean flag is removed');
  assert.equal(c.beam, 1, 'unknown cell fields are kept');
  const bad = put(doc([w('w_c', { kind: 'board', cells: 'nope' })]));
  assert.equal('cells' in bad.doc.items[0], false);
});
