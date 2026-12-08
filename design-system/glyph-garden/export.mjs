// Grows the Glyph skin's garden with the Glyph Garden Discord theme's own
// procedures and writes it out as Swift data.
//
//   node design-system/glyph-garden/export.mjs ~/Developer/tools/glyph-garden-theme \
//     > Piru/Views/Components/GlyphGardenData.swift
//
// The theme repo is not part of this one: its `src/glyph.js` (the character
// grid) and `src/flowers.js` (one procedure per flower) are imported from the
// path given. Every plant is grown on a grid of its own and cut to its bounds,
// so the app can sway each on its own root, as the theme sways its layers.
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const theme = process.argv[2];
if (!theme) { console.error('usage: node export.mjs <glyph-garden-theme>'); process.exit(1); }
const load = (f) => import(pathToFileURL(path.resolve(theme, 'src', f)).href);
const { Field, rng } = await load('glyph.js');
const F = await load('flowers.js');

const CELL = { cw: 4, ch: 6 };
// An app's tab bar and its accessory stand in front of the bottom of the
// screen, where the theme has only a text box: every plant is this much taller
// in the stem, so its head clears them.
const LIFT = 96;

// One letter per ink, by color then by mode. The app's palette holds the colors.
const INKS = ['red', 'deep', 'wine', 'rose', 'pink', 'pale', 'white', 'cream', 'gold', 'mauve', 'violet', 'lilac', 'blue', 'stem', 'leaf', 'moss', 'twig'];
const colorName = new Map(Object.entries(F.P).map(([n, c]) => [c, n]));
colorName.set('#b98a8f', 'twig');
const letter = (ink) => {
  const name = colorName.get(ink.color);
  if (!name) throw new Error('an ink with no name: ' + ink.color);
  return String.fromCharCode(97 + INKS.indexOf(name));
};

// The cells of a field, cut to their bounds: for each, its glyph, the glyph of
// the theme's second frame (three cells in ten change), its ink and its level.
function cut(f) {
  const cells = [];
  let c0 = Infinity, c1 = -1, r0 = Infinity, r1 = -1;
  const second = (() => { const noise = f.noise, r = rng(977); f.noise = noise.map((n) => (r() < 0.3 ? r() : n)); const g = Array.from({ length: f.k.length }, (_, i) => (f.k[i] >= 0 ? f.glyph(i) : '')); f.noise = noise; return g; })();
  for (let r = 0; r < f.rows; r++) for (let c = 0; c < f.cols; c++) {
    const i = r * f.cols + c; if (f.k[i] < 0) continue;
    const level = Math.min(5, Math.max(1, Math.ceil((0.1 + 0.9 * Math.pow(f.v[i], 1.5)) * 5)));
    cells.push([c, r, f.glyph(i), second[i], letter(f.inks[f.k[i]]), level]);
    c0 = Math.min(c0, c); c1 = Math.max(c1, c); r0 = Math.min(r0, r); r1 = Math.max(r1, r);
  }
  return { cells: cells.map(([c, r, ...rest]) => [c - c0, r - r0, ...rest]), c0, r0, columns: c1 - c0 + 1, rows: r1 - r0 + 1 };
}

// Runs of cells along a row: "row,column:" and then four characters a cell.
function pack(cells) {
  let out = '', last = null;
  for (const [c, r, a, b, k, level] of cells.sort((p, q) => p[1] - q[1] || p[0] - q[0])) {
    if (!last || last[1] !== r || last[0] + 1 !== c) out += `${out ? ' ' : ''}${r},${c}:`;
    out += a + b + k + level; last = [c, r];
  }
  return out;
}

const pieces = [];
// A plant, grown at the middle of a field wide enough for any of them. `at` is
// how far its root stands from the right edge of the screen.
function plant(name, at, seed, grow) {
  const W = 420, H = 360 + LIFT, f = new Field(W, H, { ...CELL, seed });
  grow(f, W / 2, H + 3, rng(seed));
  const { cells, c0, r0, columns, rows } = cut(f);
  pieces.push({ name, kind: 'plant', at, columns, rows, root: W / 2 / CELL.cw - c0, foot: f.rows - r0 - rows, cells });
}

// The theme's bed, from the right edge of the chat leftward: [plant, x from
// the right, height, size, options]. The right end is the showpiece, and a
// phone shows only that; the rest carries on for wider windows.
const BED = [
  ['spiderLily', 80, 162, 1], ['spiderLily', 168, 128, 0.8],
  ['hydrangea', 238, 112, 1.1],
  ['rose', 412, 112, 1.3], ['cosmos', 470, 158, 1.25], ['daisy', 506, 96, 1.2], ['lavender', 548, 120, 1.2], ['lavender', 562, 96, 1.1], ['lavender', 536, 84, 1],
  ['forgetMeNot', 596, 54, 1.1], ['camellia', 636, 104, 1.25], ['bellflower', 668, 124, 1.15], ['tulip', 690, 92, 1.3], ['tulip', 716, 66, 1.1, { k: F.K.pale, k2: F.K.pink }], ['babysBreath', 772, 150, 1],
  ['poppy', 850, 118, 1.25], ['poppy', 894, 78, 1], ['mum', 962, 100, 1.2], ['bleedingHeart', 1010, 108, 1.1],
  ['dandelion', 1100, 112, 1.2], ['valleyLily', 1160, 84, 1], ['foxglove', 1218, 130, 1.1], ['cosmos', 1262, 88, 1.1, { k: F.K.white, k2: F.K.pink }],
  ['forgetMeNot', 1300, 62, 1.1], ['spiderLily', 1340, 110, 0.75], ['bellflower', 1378, 120, 1.1], ['iris', 1404, 96, 1, { fall: F.K.rose, std: F.K.pale }], ['daisy', 1450, 70, 1.1], ['lavender', 1480, 74, 1],
];
// Tall ones first, so the short ones stand in front.
[...BED].sort((a, b) => b[2] - a[2]).forEach(([name, at, h, S, o], i) => {
  plant(name, at, 500 + i * 7 + at, (f, x, base, r) => F[name](f, x, base, h + LIFT, r, S, o));
});
// The hero, Iris sanguinea, with the small one beside it, as the theme has it
// on a layer of its own.
plant('irisHero', 318, 41, (f, x, base, r) => {
  F.grass(f, x - 18, base, 34 + LIFT * 0.4, r, 7);
  F.iris(f, x - 72, base, 150 + LIFT, r, 1.15, { fall: F.K.mauve, std: F.K.lilac });
  F.iris(f, x, base, 218 + LIFT, r, 1.9);
});
// Grass: a strip that repeats along the bottom.
{
  const W = 480, H = 60 + LIFT, f = new Field(W, H, { ...CELL, seed: 5 }), r = rng(5);
  for (let x = 6; x < W; x += r.range(14, 30)) F.grass(f, x, H + 3, r.range(10, 34) + LIFT, r, 4);
  const { cells, c0, r0, columns, rows } = cut(f);
  pieces.push({ name: 'grass', kind: 'strip', at: 0, columns: W / CELL.cw, rows, root: -c0, foot: f.rows - r0 - rows, cells });
}
// Wisteria: the vine with its leaflets, a strip that repeats along the top,
// and the racemes, each on its own so it can swing from where it hangs.
{
  const W = 480, H = 60, f = new Field(W, H, { ...CELL, seed: 8 }), r = rng(8), vine = [];
  for (let x = -10; x <= W + 10; x += 20) vine.push([x, 7 + Math.sin(x * (Math.PI * 2 / W) * 2) * 3]);
  f.line(vine, F.K.twig, 0.75, f.cw * 0.4);
  for (let x = 12; x < W; x += r.range(34, 70)) {
    const pts = F.curve(x, 8, x + r.range(-14, 14), r.range(26, 44), r.range(-0.2, 0.2), 8); f.line(pts, F.K.leaf, 0.5);
    for (let i = 2; i < pts.length; i += 2) for (const s of [-1, 1]) f.petal(pts[i][0], pts[i][1], Math.PI / 2 - s * 1.1, 9, 2.5, s > 0 ? F.K.leaf : F.K.moss, { v: 0.6 });
  }
  const { cells, c0, r0, columns, rows } = cut(f);
  pieces.push({ name: 'vine', kind: 'strip', at: 0, columns: W / CELL.cw, rows, root: -c0, foot: r0, cells });
}
{
  // Heavier toward the right, as in the theme: long clusters there, thinning
  // and shortening to the left.
  const r = rng(53);
  let at = 14, n = 0;
  while (at < 1500) {
    const t = Math.max(0, 1 - at / 420), L = (46 + 170 * t) * r.range(0.5, 1);
    const W = 160, H = 260, f = new Field(W, H, { ...CELL, seed: 60 + n });
    F.raceme(f, W / 2, 4, L, 5 + L * 0.07, rng(60 + n), { amp: 4 });
    const { cells, c0, r0, columns, rows } = cut(f);
    pieces.push({ name: 'raceme', kind: 'hang', at, columns, rows, root: W / 2 / CELL.cw - c0, foot: r0, cells });
    at += r.range(17, 34) * (t > 0.15 ? 1 : 2.4); n++;
  }
}
// Loose petals: a tile that repeats, for the slow fall.
{
  const W = 600, H = 800, f = new Field(W, H, { ...CELL, seed: 31 }), r = rng(31);
  for (let i = 0; i < 26; i++) f.plot(r.range(0, W), r.range(0, H), r.pick([F.K.pale, F.K.pink, F.K.lilac, F.K.mauve, F.K.violet]), r.range(0.4, 0.9));
  const { cells } = (() => { const c = cut(f); return { cells: c.cells.map(([x, y, ...rest]) => [x + c.c0, y + c.r0, ...rest]) }; })();
  pieces.push({ name: 'petals', kind: 'tile', at: 0, columns: W / CELL.cw, rows: Math.ceil(H / CELL.ch), root: 0, foot: 0, cells });
}

const total = pieces.reduce((n, p) => n + p.cells.length, 0);
const lines = [
  '// swiftformat:disable all',
  '',
  '// Generated by design-system/glyph-garden/export.mjs from the Glyph Garden',
  '// Discord theme\'s own flower procedures. Do not edit: change the script, or',
  '// the theme, and run it again.',
  '//',
  `// ${pieces.length} pieces, ${total} cells.`,
  'nonisolated extension GlyphGarden {',
  `    /// One letter an ink, from "a": ${INKS.join(', ')}.`,
  `    static let inkNames = [${INKS.map((n) => `"${n}"`).join(', ')}]`,
  `    /// A cell of the theme's grid, in points.`,
  `    static let cellWidth = ${CELL.cw}.0`,
  `    static let cellHeight = ${CELL.ch}.0`,
  '',
  '    static let sources: [Source] = [',
  ...pieces.map((p) => `        Source(name: "${p.name}", kind: .${p.kind}, at: ${p.at.toFixed(1)}, columns: ${p.columns}, rows: ${p.rows}, root: ${p.root.toFixed(2)}, foot: ${p.foot}, cells: #"${pack(p.cells)}"#),`),
  '    ]',
  '}',
  '',
];
process.stdout.write(lines.join('\n'));
