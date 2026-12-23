# DW Bar 2.0.3 — 小工具（widgets）: shared contract

One list of "小工具" per DW Bar account, shared by Windows, Mac and iPhone. This file is the
contract between the Worker (`site/`), the desktop app (`crates/`, `src-tauri/`, `src/`) and iOS (`ios/`).

## Kinds (six, plus `board` since 2.0.6)

| kind | 中文 | What it shows |
|---|---|---|
| `countdown` | 倒數日 | days until a date (or days since it: 正數) |
| `mix` | 電量 ｜ AI | batteries and AI usage together, with a divider between them |
| `code` | QR／條碼方案 | a saved QR code or barcode, shown large on click / in the widget |
| `clock` | 世界時鐘 | 1–4 time zones |
| `pomodoro` | 番茄鐘 | work / break timer |
| `progress` | 年度進度 | how much of the year / month / week / day / a custom span has passed |
| `board` | 組合看板 (2.0.6) | one large widget: countdowns, AI usage, Bluetooth / device batteries, codes, clocks and progress on a grid, each cell with its own style |

## Document (JSON)

```jsonc
{
  "v": 1,
  "groups": [ { "id": "g_ab12", "name": "生活", "updated": 1766300000000 } ],   // ordered; categories
  "items":  [ Widget, ... ],                                                   // ordered
  "deleted": [ { "id": "w_x1", "at": 1766300000000 } ]                         // tombstones (items and groups), kept 30 days
}
```

Common fields of every `Widget`:

| field | type | notes |
|---|---|---|
| `id` | string | 1–40 chars `[A-Za-z0-9_-]`; clients make it: `w_` + 10 random base36 chars (groups: `g_`) |
| `kind` | string | one of the six above; unknown kinds are kept and passed through untouched (forward compatible) |
| `name` | string | ≤ 60 chars, may be empty (clients then show a default name per kind) |
| `group` | string | a group id, or `""` (no category) |
| `order` | number | sort key (float); clients sort ascending, then by id |
| `updated` | number | Unix **ms** of the last edit on the client that made it |
| `local` | bool | `true` = 只存在這台裝置: never uploaded; lives only in the device's own copy |

Per kind (all fields optional on read; clients fill defaults):

```jsonc
// countdown
{ "date": "2027-01-13", "time": "",            // "" = whole day (counts calendar days); "HH:MM" = exact time
  "repeat": "none",                              // none | weekly | monthly | yearly (rolls to the next occurrence once passed)
  "mode": "auto",                                // auto (count down, then count up after the date) | down | up
  "start": "",                                   // optional "YYYY-MM-DD": progress bar from start → date
  "color": "amber" }                             // amber | purple | green | red | blue

// mix
{ "entries": [                                    // in order; ≤ 8
    { "type": "battery", "device": "this" },     // "this" = the device showing it; else an account device id
    { "type": "bt", "device": "<account device id>", "id": "<bluetooth device id from that device's snapshot>" },
    { "type": "divider" },
    { "type": "ai", "agent": "claude", "device": "" } ] }   // device "" = best reading across the account

// code
{ "format": "qr",                                // qr | code128 | ean13
  "content": "WIFI:T:WPA;S:Dorm-5G;P:...;;",     // the exact text encoded, ≤ 1000 chars (ean13: 12 or 13 digits)
  "qr_type": "wifi",                             // url | text | wifi | contact | "" — editor helper only
  "fields": { "ssid": "Dorm-5G", "password": "...", "security": "WPA", "hidden": false } }  // editor form state, ≤ 2 KB

// clock
{ "zones": [ { "tz": "Asia/Kuala_Lumpur", "label": "檳城" } ],   // IANA ids, 1–4
  "h24": true }

// pomodoro (settings only; the running timer is per device and never synced)
{ "work": 25, "short": 5, "long": 15, "rounds": 4 }    // minutes; rounds = work sessions before a long break

// progress
{ "period": "year",                               // year | month | week | day | custom
  "start": "", "end": "" }                        // custom only, "YYYY-MM-DD"

// board (組合看板, 2.0.6): a grid of cells, each showing one thing in its own style
{ "cols": 4,                                      // grid columns, 2–6
  "cells": [                                      // ≤ 16, in order (the order fills free spots)
    { "key": "c_ab12cd34ef",                      // the cell's own id, [A-Za-z0-9_-]{1,40}
      "type": "countdown",                        // countdown | ai | bt | battery | code | clock | progress
                                                  //   (an unknown type is kept and drawn as an empty cell)
      "ref": "",                                  // countdown / code / clock / progress: a saved 小工具 of that kind
                                                  //   ("" = the first one; progress "" = 今年)
      "agent": "claude",                          // ai
      "device": "",                               // ai: "" = best reading across the account
                                                  // battery: "this" or an account device id; bt: the device that reads it
      "id": "",                                   // bt: the Bluetooth device id from that device's snapshot
      "zone": 0,                                  // clock: which of the clock's time zones (0–3)
      "x": -1, "y": -1,                           // grid position (0-based); -1 = placed automatically
      "w": 1, "h": 1,                             // size in grid cells: w 1–cols, h 1–4
      "style": "ring",                            // value cells (countdown, ai, bt, battery, progress): ring | bar | number | text | dots
                                                  // clock: digital | analog | list;  code: code | label
      "color": "auto",                            // auto | amber | purple | green | red | blue
      "label": "",                                // ≤ 30 chars; "" = the default name
      "show_label": true, "show_value": true, "show_icon": true } ] }
```

### 組合看板 layout (identical on desktop and iOS)

1. Clamp each cell: `w` to 1…`cols`, `h` to 1…4.
2. Cells (in order) that have `x ≥ 0` and `y ≥ 0`: move `x` left to `cols − w` if needed, and place the
   cell there when none of its squares is taken.
3. Every other cell (in order, including those step 2 could not place): the first free spot,
   scanning rows from the top and, in each row, columns from the left.
4. The board has as many rows as the lowest placed cell reaches. Rows share the height evenly:
   with more rows they get shorter, up to 3 rows (iPhone medium) or 6 rows (large, extra large);
   cells below that are left out (the app's editor marks them). A desktop card grows to fit every row.

Values: countdown = the countdown's progress bar when it has a start date, otherwise
`1 − min(days, 100) / 100` (fuller as the day comes); ai = the remaining percent of its tightest window;
bt / battery = battery percent (an offline reader shows 斷線); progress = the share passed.
`auto` colour: the countdown's own colour, the level colour for AI and batteries, amber for progress.
Battery levels: 50 % and up green, 20 to 49 % orange, 19 % and below red. With Low Power Mode / energy
saver on (2.0.8, `snapshot.battery.low_power`): 20 % and up orange, 19 % and below red, also in a cell with
its own `color`. Bluetooth devices have no such mode; without the field (2.0.7 and older) the first rule applies.

Validation (server and clients): strings are trimmed to their limits, numbers clamped
(pomodoro 1–180 min, rounds 1–12; board cols 2–6, ≤ 16 cells, cell w 1–6, h 1–4, x / y −1–63, zone 0–3), unknown fields kept as-is. Whole document ≤ 64 KB, ≤ 200 items, ≤ 30 groups.

### Content rules

- **EAN-13**: 12 digits (client adds the check digit) or 13 digits with a correct check digit.
- **Code 128**: printable ASCII 32–126, ≤ 80 chars.
- **QR Wi-Fi**: `WIFI:T:<WPA|WEP|nopass>;S:<ssid>;P:<password>;H:<true|false>;;` with `\ ; , : "` escaped by `\`.
- **QR contact**: vCard 3.0 (`BEGIN:VCARD`, `VERSION:3.0`, `N:`, `FN:`, `TEL:`, `EMAIL:`, `END:VCARD`).

## Sync API (Worker)

Bearer access token, same as `/api/state`.

- `GET /api/widgets` → `200 { "doc": Document, "updated": <ms> }` (no doc yet: `{ "doc": { "v":1, "groups":[], "items":[], "deleted":[] }, "updated": 0 }`)
- `PUT /api/widgets` body `{ "doc": Document }` (≤ 64 KB) → the server **merges** and answers
  `200 { "doc": merged, "updated": <ms> }`. 400 `bad_request` on invalid JSON, 413 `too_large`,
  429 `rate` (`Retry-After`) if the same device PUTs again within 2 s.

### Merge (identical on server, desktop and iOS; desktop and iOS also use it to fold the server copy into the local one)

1. Union items by `id`. When both sides have one, keep the one with the larger `updated`
   (tie: keep the server's / the incoming remote copy).
2. Union tombstones by `id` (keep the larger `at`). Drop an item whose tombstone `at` ≥ the item's `updated`;
   an item edited after its tombstone survives (and its tombstone is dropped).
3. Groups: same rule as items (by `id`, `updated`, tombstones). Groups may carry an optional
   `order` (missing = 0) and are sorted by `order`, then `id` (plain byte order). Group names ≤ 60 chars.
   Clients only: a tombstone under one of their own `local: true` items is kept (not dropped as
   "revived"). Switching an item to 只存在這台裝置 writes a tombstone at `updated - 1`, so the next
   PUT makes the server drop its older copy while the device keeps its own.
4. Drop tombstones older than 30 days. Drop items with `local: true` (server only — clients keep theirs).
5. Sort items by `order`, then `id`.

Clients: keep the document in their own storage (desktop `%LOCALAPPDATA%\DWBar\widgets.json` /
`~/Library/Application Support/DWBar/widgets.json`; iOS App Group `widgets.json`), edit locally, then
`PUT` (without `local` items) at most once every few seconds after an edit and `GET` on start, on
app foreground and with the regular cloud refresh. Signed out: the local copy still works.

## Bar blocks (desktop `config.bar.items`)

New `BarItem.kind` values:

- `"widget"` — `id` = a widget id (countdown, code, clock, pomodoro, progress). Click: countdown/clock/progress open a small popover with details; `code` opens the large code; `pomodoro` starts / pauses.
- `"divider"` — a thin vertical line `｜` inside the capsule (unlike `"split"`, which starts a new capsule).

## Desktop cards (桌面浮動小卡)

`config.cards: [ { "id": <widget id>, "x": i32, "y": i32, "w": u32, "h": u32, "locked": bool, "opacity": u8 (30–100) } ]` — local to that computer.
Each card is its own borderless, transparent window kept at the desktop level (below normal windows), label `card-<id>`, page `card.html?id=<id>`.
