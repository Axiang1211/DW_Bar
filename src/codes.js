// QR codes and barcodes for 小工具 (2.0.3), with no outside library:
// - QR: byte mode (UTF-8), error correction level M, versions 1–40, mask chosen by penalty score
// - Code 128: code set B (printable ASCII), or code set C for an even run of digits
// - EAN-13: 12 digits (the check digit is added) or 13 with a correct check digit
// `encode()` makes the code, `svg()` draws it crisp (quiet zone included), `canvas()` draws it for
// a PNG. Also builds the Wi-Fi and contact (vCard) texts the editor offers.

// ───────────────────────── QR ─────────────────────────

// Level M, index = version.
const ECC_PER_BLOCK = [-1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28];
const ECC_BLOCKS = [-1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49];
const FORMAT_M = 0; // level M's two format bits
export const QR_MAX_BYTES = 2331; // version 40-M, byte mode

function rawModules(ver) {
  let r = (16 * ver + 128) * ver + 64;
  if (ver >= 2) {
    const n = Math.floor(ver / 7) + 2;
    r -= (25 * n - 10) * n - 55;
    if (ver >= 7) r -= 36;
  }
  return r;
}
const dataCodewords = (ver) => Math.floor(rawModules(ver) / 8) - ECC_PER_BLOCK[ver] * ECC_BLOCKS[ver];

function gfMul(x, y) {
  let z = 0;
  for (let i = 7; i >= 0; i--) {
    z = (z << 1) ^ ((z >>> 7) * 0x11d);
    z ^= ((y >>> i) & 1) * x;
  }
  return z;
}
function rsDivisor(degree) {
  const r = new Array(degree).fill(0);
  r[degree - 1] = 1;
  let root = 1;
  for (let i = 0; i < degree; i++) {
    for (let j = 0; j < r.length; j++) {
      r[j] = gfMul(r[j], root);
      if (j + 1 < r.length) r[j] ^= r[j + 1];
    }
    root = gfMul(root, 0x02);
  }
  return r;
}
function rsRemainder(data, divisor) {
  const r = divisor.map(() => 0);
  for (const b of data) {
    const factor = b ^ r.shift();
    r.push(0);
    divisor.forEach((c, i) => (r[i] ^= gfMul(c, factor)));
  }
  return r;
}

function utf8(text) {
  return [...new TextEncoder().encode(String(text))];
}

/** The data codewords (mode, count, bytes, terminator, padding) for `bytes` at `ver`. */
function dataBits(bytes, ver) {
  const bits = [];
  const put = (v, n) => {
    for (let i = n - 1; i >= 0; i--) bits.push((v >>> i) & 1);
  };
  put(0b0100, 4);
  put(bytes.length, ver <= 9 ? 8 : 16);
  for (const b of bytes) put(b, 8);
  const cap = dataCodewords(ver) * 8;
  put(0, Math.min(4, cap - bits.length));
  put(0, (8 - (bits.length % 8)) % 8);
  for (let pad = 0xec; bits.length < cap; pad ^= 0xec ^ 0x11) put(pad, 8);
  const out = [];
  for (let i = 0; i < bits.length; i += 8) out.push(bits.slice(i, i + 8).reduce((a, b) => (a << 1) | b, 0));
  return out;
}

function interleave(data, ver) {
  const blocks = ECC_BLOCKS[ver];
  const eccLen = ECC_PER_BLOCK[ver];
  const raw = Math.floor(rawModules(ver) / 8);
  const shortBlocks = blocks - (raw % blocks);
  const shortLen = Math.floor(raw / blocks);
  const div = rsDivisor(eccLen);
  const all = [];
  for (let i = 0, k = 0; i < blocks; i++) {
    const dat = data.slice(k, k + shortLen - eccLen + (i < shortBlocks ? 0 : 1));
    k += dat.length;
    const ecc = rsRemainder(dat, div);
    if (i < shortBlocks) dat.push(0);
    all.push(dat.concat(ecc));
  }
  const out = [];
  for (let i = 0; i < all[0].length; i++) {
    all.forEach((b, j) => {
      if (i !== shortLen - eccLen || j >= shortBlocks) out.push(b[i]);
    });
  }
  return out;
}

function alignPositions(ver, size) {
  if (ver === 1) return [];
  const n = Math.floor(ver / 7) + 2;
  const step = ver === 32 ? 26 : Math.ceil((ver * 4 + 4) / (n * 2 - 2)) * 2;
  const r = [6];
  for (let pos = size - 7; r.length < n; pos -= step) r.splice(1, 0, pos);
  return r;
}

const MASKS = [
  (x, y) => (x + y) % 2 === 0,
  (x, y) => y % 2 === 0,
  (x) => x % 3 === 0,
  (x, y) => (x + y) % 3 === 0,
  (x, y) => (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0,
  (x, y) => ((x * y) % 2) + ((x * y) % 3) === 0,
  (x, y) => (((x * y) % 2) + ((x * y) % 3)) % 2 === 0,
  (x, y) => (((x + y) % 2) + ((x * y) % 3)) % 2 === 0,
];

function buildQR(codewords, ver, mask) {
  const size = ver * 4 + 17;
  const m = Array.from({ length: size }, () => new Array(size).fill(false));
  const fn = Array.from({ length: size }, () => new Array(size).fill(false));
  const set = (x, y, dark) => {
    m[y][x] = dark;
    fn[y][x] = true;
  };
  for (let i = 0; i < size; i++) {
    set(6, i, i % 2 === 0);
    set(i, 6, i % 2 === 0);
  }
  const finder = (cx, cy) => {
    for (let dy = -4; dy <= 4; dy++) {
      for (let dx = -4; dx <= 4; dx++) {
        const d = Math.max(Math.abs(dx), Math.abs(dy));
        const x = cx + dx;
        const y = cy + dy;
        if (x >= 0 && x < size && y >= 0 && y < size) set(x, y, d !== 2 && d !== 4);
      }
    }
  };
  finder(3, 3);
  finder(size - 4, 3);
  finder(3, size - 4);
  const al = alignPositions(ver, size);
  for (let i = 0; i < al.length; i++) {
    for (let j = 0; j < al.length; j++) {
      if ((i === 0 && j === 0) || (i === 0 && j === al.length - 1) || (i === al.length - 1 && j === 0)) continue;
      for (let dy = -2; dy <= 2; dy++) for (let dx = -2; dx <= 2; dx++) set(al[i] + dx, al[j] + dy, Math.max(Math.abs(dx), Math.abs(dy)) !== 1);
    }
  }
  // Format bits (written again after masking).
  const format = () => {
    const data = (FORMAT_M << 3) | mask;
    let rem = data;
    for (let i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
    const bits = ((data << 10) | rem) ^ 0x5412;
    const bit = (i) => ((bits >>> i) & 1) !== 0;
    for (let i = 0; i <= 5; i++) set(8, i, bit(i));
    set(8, 7, bit(6));
    set(8, 8, bit(7));
    set(7, 8, bit(8));
    for (let i = 9; i < 15; i++) set(14 - i, 8, bit(i));
    for (let i = 0; i < 8; i++) set(size - 1 - i, 8, bit(i));
    for (let i = 8; i < 15; i++) set(8, size - 15 + i, bit(i));
    set(8, size - 8, true);
  };
  format();
  if (ver >= 7) {
    let rem = ver;
    for (let i = 0; i < 12; i++) rem = (rem << 1) ^ ((rem >>> 11) * 0x1f25);
    const bits = (ver << 12) | rem;
    for (let i = 0; i < 18; i++) {
      const dark = ((bits >>> i) & 1) !== 0;
      const a = size - 11 + (i % 3);
      const b = Math.floor(i / 3);
      set(a, b, dark);
      set(b, a, dark);
    }
  }
  // Data, in the zigzag order.
  let i = 0;
  for (let right = size - 1; right >= 1; right -= 2) {
    if (right === 6) right = 5;
    for (let vert = 0; vert < size; vert++) {
      for (let j = 0; j < 2; j++) {
        const x = right - j;
        const up = ((right + 1) & 2) === 0;
        const y = up ? size - 1 - vert : vert;
        if (!fn[y][x] && i < codewords.length * 8) {
          m[y][x] = ((codewords[i >>> 3] >>> (7 - (i & 7))) & 1) !== 0;
          i++;
        }
      }
    }
  }
  const f = MASKS[mask];
  for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) if (!fn[y][x] && f(x, y)) m[y][x] = !m[y][x];
  format();
  return m;
}

/** The usual penalty score (runs, 2×2 blocks, finder-like patterns, dark balance). */
function penalty(m) {
  const size = m.length;
  let score = 0;
  const lines = [];
  for (let y = 0; y < size; y++) lines.push(m[y]);
  for (let x = 0; x < size; x++) lines.push(m.map((row) => row[x]));
  const pat1 = [true, false, true, true, true, false, true, false, false, false, false];
  const pat2 = [false, false, false, false, true, false, true, true, true, false, true];
  for (const line of lines) {
    let run = 1;
    for (let i = 1; i <= line.length; i++) {
      if (i < line.length && line[i] === line[i - 1]) run++;
      else {
        if (run >= 5) score += 3 + (run - 5);
        run = 1;
      }
    }
    for (let i = 0; i + 11 <= line.length; i++) {
      let a = true;
      let b = true;
      for (let k = 0; k < 11 && (a || b); k++) {
        if (line[i + k] !== pat1[k]) a = false;
        if (line[i + k] !== pat2[k]) b = false;
      }
      if (a) score += 40;
      if (b) score += 40;
    }
  }
  for (let y = 0; y + 1 < size; y++) {
    for (let x = 0; x + 1 < size; x++) {
      const c = m[y][x];
      if (c === m[y][x + 1] && c === m[y + 1][x] && c === m[y + 1][x + 1]) score += 3;
    }
  }
  let dark = 0;
  for (const row of m) for (const c of row) if (c) dark++;
  const total = size * size;
  score += Math.max(0, Math.ceil(Math.abs(dark * 20 - total * 10) / total) - 1) * 10;
  return score;
}

/** A QR code of `text` (UTF-8, level M): a square boolean matrix (true = dark). Throws "too_long". */
export function qr(text) {
  const bytes = utf8(text);
  let ver = 1;
  for (; ver <= 40; ver++) {
    const need = 4 + (ver <= 9 ? 8 : 16) + bytes.length * 8;
    if (need <= dataCodewords(ver) * 8) break;
  }
  if (ver > 40) throw new Error("too_long");
  const codewords = interleave(dataBits(bytes, ver), ver);
  let best = null;
  let bestScore = Infinity;
  for (let mask = 0; mask < 8; mask++) {
    const m = buildQR(codewords, ver, mask);
    const s = penalty(m);
    if (s < bestScore) {
      best = m;
      bestScore = s;
    }
  }
  return best;
}

// ───────────────────────── Code 128 ─────────────────────────

const C128 = [
  "212222", "222122", "222221", "121223", "121322", "131222", "122213", "122312", "132212", "221213",
  "221312", "231212", "112232", "122132", "122231", "113222", "123122", "123221", "223211", "221132",
  "221231", "213212", "223112", "312131", "311222", "321122", "321221", "312212", "322112", "322211",
  "212123", "212321", "232121", "111323", "131123", "131321", "112313", "132113", "132311", "211313",
  "231113", "231311", "112133", "112331", "132131", "113123", "113321", "133121", "313121", "211331",
  "231131", "213113", "213311", "213131", "311123", "311321", "331121", "312113", "312311", "332111",
  "314111", "221411", "431111", "111224", "111422", "121124", "121421", "141122", "141221", "112214",
  "112412", "122114", "122411", "142112", "142211", "241211", "221114", "413111", "241112", "134111",
  "111242", "121142", "121241", "114212", "124112", "124211", "411212", "421112", "421211", "212141",
  "214121", "412121", "111143", "111341", "131141", "114113", "114311", "411113", "411311", "113141",
  "114131", "311141", "411131", "211412", "211214", "211232", "2331112",
];
const START_B = 104;
const START_C = 105;
const STOP = 106;

/** Code 128 symbol values (start, data, check) for `text`: code set C for an even run of digits, else B. */
export function code128Values(text) {
  const s = String(text);
  let vals;
  if (/^\d+$/.test(s) && s.length >= 4 && s.length % 2 === 0) {
    vals = [START_C];
    for (let i = 0; i < s.length; i += 2) vals.push(parseInt(s.slice(i, i + 2), 10));
  } else {
    vals = [START_B, ...[...s].map((c) => c.charCodeAt(0) - 32)];
  }
  const check = vals.reduce((sum, v, i) => sum + v * (i === 0 ? 1 : i), 0) % 103;
  return [...vals, check, STOP];
}

/** The modules of a Code 128 barcode as "1" (bar) / "0" (space). */
export function code128(text) {
  return code128Values(text)
    .map((v) => [...C128[v]].map((w, i) => (i % 2 === 0 ? "1" : "0").repeat(+w)).join(""))
    .join("");
}

// ───────────────────────── EAN-13 ─────────────────────────

const EAN_L = ["0001101", "0011001", "0010011", "0111101", "0100011", "0110001", "0101111", "0111011", "0110111", "0001011"];
const EAN_G = ["0100111", "0110011", "0011011", "0100001", "0011101", "0111001", "0000101", "0010001", "0001001", "0010111"];
const EAN_R = ["1110010", "1100110", "1101100", "1000010", "1011100", "1001110", "1010000", "1000100", "1001000", "1110100"];
const EAN_PARITY = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG", "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"];

/** The check digit of 12 digits. */
export function ean13Check(d12) {
  let sum = 0;
  for (let i = 0; i < 12; i++) sum += +d12[i] * (i % 2 === 0 ? 1 : 3);
  return (10 - (sum % 10)) % 10;
}

/** 12 or 13 digits → the 13 digits (check digit added / verified), or null. */
export function ean13Full(text) {
  const t = String(text).trim();
  if (/^\d{12}$/.test(t)) return t + ean13Check(t);
  if (/^\d{13}$/.test(t) && ean13Check(t.slice(0, 12)) === +t[12]) return t;
  return null;
}

/** The 95 modules of an EAN-13 barcode. */
export function ean13(text) {
  const d = ean13Full(text);
  if (!d) throw new Error("ean13");
  const par = EAN_PARITY[+d[0]];
  let out = "101";
  for (let i = 1; i <= 6; i++) out += (par[i - 1] === "L" ? EAN_L : EAN_G)[+d[i]];
  out += "01010";
  for (let i = 7; i <= 12; i++) out += EAN_R[+d[i]];
  return out + "101";
}

// ───────────────────────── content ─────────────────────────

/** Why `content` can't be encoded as `format` ("" = fine). The settings page translates the codes. */
export function invalid(format, content) {
  const s = String(content ?? "");
  if (format === "ean13") {
    if (!/^\d*$/.test(s.trim())) return "ean_digits";
    const t = s.trim();
    if (t.length !== 12 && t.length !== 13) return "ean_length";
    return ean13Full(t) ? "" : "ean_check";
  }
  if (format === "code128") {
    if (!s.length) return "empty";
    if (s.length > 80) return "c128_long";
    return /^[\x20-\x7e]+$/.test(s) ? "" : "c128_chars";
  }
  if (!s.length) return "empty";
  if ([...s].length > 1000) return "qr_long";
  return utf8(s).length > QR_MAX_BYTES ? "qr_long" : "";
}

/**
 * The code to draw: { kind: "qr", modules } or { kind: "bars", bits, text, ean }.
 * Throws when the content is invalid (see `invalid`).
 */
export function encode(format, content) {
  const why = invalid(format, content);
  if (why) throw new Error(why);
  if (format === "ean13") {
    const d = ean13Full(content);
    return { kind: "bars", bits: ean13(d), text: d, ean: true };
  }
  if (format === "code128") return { kind: "bars", bits: code128(content), text: String(content), ean: false };
  return { kind: "qr", modules: qr(content) };
}

const wifiEsc = (s) => String(s ?? "").replace(/([\\;,:"])/g, "\\$1");
/** `WIFI:T:<WPA|WEP|nopass>;S:<ssid>;P:<password>;H:<true|false>;;` (contract). */
export function wifiContent({ ssid = "", password = "", security = "WPA", hidden = false } = {}) {
  const t = security === "WEP" ? "WEP" : security === "nopass" || security === "" ? "nopass" : "WPA";
  return `WIFI:T:${t};S:${wifiEsc(ssid)};P:${t === "nopass" ? "" : wifiEsc(password)};H:${hidden ? "true" : "false"};;`;
}

const vEsc = (s) => String(s ?? "").replace(/\\/g, "\\\\").replace(/\n/g, "\\n").replace(/([;,])/g, "\\$1");
/** A vCard 3.0 contact (contract: BEGIN, VERSION, N, FN, TEL, EMAIL, END; ORG when given). */
export function vcardContent({ name = "", phone = "", email = "", org = "" } = {}) {
  const lines = ["BEGIN:VCARD", "VERSION:3.0", `N:${vEsc(name)};;;;`, `FN:${vEsc(name)}`];
  if (org) lines.push(`ORG:${vEsc(org)}`);
  if (phone) lines.push(`TEL:${vEsc(phone)}`);
  if (email) lines.push(`EMAIL:${vEsc(email)}`);
  lines.push("END:VCARD");
  return lines.join("\r\n");
}

// ───────────────────────── drawing ─────────────────────────

const xmlEsc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);

/**
 * The code as an SVG string, black on white with its quiet zone, `shape-rendering: crispEdges`.
 * Barcodes get their digits underneath (`text: false` to leave them out).
 */
export function svg(code, { text = true, cls = "code-svg" } = {}) {
  if (code.kind === "qr") {
    const n = code.modules.length;
    const q = 4;
    let d = "";
    code.modules.forEach((row, y) => {
      for (let x = 0; x < n; x++) {
        if (!row[x]) continue;
        let w = 1;
        while (x + w < n && row[x + w]) w++;
        d += `M${x + q} ${y + q}h${w}v1h-${w}z`;
        x += w - 1;
      }
    });
    const s = n + q * 2;
    return `<svg class="${cls}" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${s} ${s}" shape-rendering="crispEdges"><rect width="${s}" height="${s}" fill="#fff"/><path d="${d}" fill="#000"/></svg>`;
  }
  const bits = code.bits;
  const qL = code.ean ? 11 : 10;
  const qR = code.ean ? 7 : 10;
  const W = bits.length + qL + qR;
  const barH = 50;
  const H = text ? 62 : 56;
  // EAN-13: the guard bars run down past the digits.
  const guard = (i) => code.ean && (i < 3 || (i >= 45 && i < 50) || i >= 92);
  let d = "";
  for (let i = 0; i < bits.length; i++) {
    if (bits[i] !== "1") continue;
    let w = 1;
    while (i + w < bits.length && bits[i + w] === "1" && guard(i + w) === guard(i)) w++;
    const h = barH + (guard(i) && text ? 6 : 0);
    d += `M${i + qL} 3h${w}v${h}h-${w}z`;
    i += w - 1;
  }
  let label = "";
  if (text) {
    const y = barH + 11;
    const font = `font-family="ui-monospace,Consolas,monospace" font-size="9" fill="#000"`;
    if (code.ean) {
      const t = code.text;
      label = `<text x="${qL - 2}" y="${y}" text-anchor="end" ${font}>${t[0]}</text>` +
        `<text x="${qL + 24}" y="${y}" text-anchor="middle" textLength="38" ${font}>${t.slice(1, 7)}</text>` +
        `<text x="${qL + 71}" y="${y}" text-anchor="middle" textLength="38" ${font}>${t.slice(7)}</text>`;
    } else {
      label = `<text x="${W / 2}" y="${y}" text-anchor="middle" ${font}>${xmlEsc(code.text)}</text>`;
    }
  }
  return `<svg class="${cls}" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}" preserveAspectRatio="xMidYMid meet" shape-rendering="crispEdges"><rect width="${W}" height="${H}" fill="#fff"/><path d="${d}" fill="#000"/>${label}</svg>`;
}

/** The code drawn on a canvas, `scale` px per module (for 複製圖片 / saving a PNG). */
export function canvas(code, scale = 8) {
  const c = document.createElement("canvas");
  const g = c.getContext("2d");
  if (code.kind === "qr") {
    const n = code.modules.length + 8;
    c.width = c.height = n * scale;
    g.fillStyle = "#fff";
    g.fillRect(0, 0, c.width, c.height);
    g.fillStyle = "#000";
    code.modules.forEach((row, y) => row.forEach((dark, x) => dark && g.fillRect((x + 4) * scale, (y + 4) * scale, scale, scale)));
    return c;
  }
  const qL = code.ean ? 11 : 10;
  const qR = code.ean ? 7 : 10;
  const s = Math.max(2, Math.round(scale / 2));
  c.width = (code.bits.length + qL + qR) * s;
  c.height = 64 * s;
  g.fillStyle = "#fff";
  g.fillRect(0, 0, c.width, c.height);
  g.fillStyle = "#000";
  for (let i = 0; i < code.bits.length; i++) if (code.bits[i] === "1") g.fillRect((i + qL) * s, 3 * s, s, 50 * s);
  g.font = `${9 * s}px ui-monospace, Consolas, monospace`;
  g.textAlign = "center";
  g.fillText(code.text, c.width / 2, 62 * s);
  return c;
}
