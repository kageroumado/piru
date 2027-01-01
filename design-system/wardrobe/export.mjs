// Builds Piru's wardrobe and writes it out for the app.
//
//   node design-system/wardrobe/export.mjs
//   node design-system/wardrobe/export.mjs --check [piece,piece]   only look for clipping in motion
//
// Reads geom.mjs (vectors, nodes, curves, meshes), core.js (shapes, bending, motion), pieces.js
// (every piece), view.js (seats, looks, dressing) and fit.js (which pieces cross) from this folder,
// and writes
//   Piru/Resources/Wardrobe/wardrobe.json   the catalog: pieces, colors, nodes, motion, pairs
//   Piru/Resources/Wardrobe/wardrobe.bin    the meshes
// WARDROBE_OUT=<folder> writes them somewhere else. Nothing here ships in the app but the two files.
// Every color is written as linear Display P3, which the renderer lights; a swatch is P3 under its transfer
// curve, as Color(.displayP3, …) takes it.
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
import * as Geom from './geom.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const out = process.env.WARDROBE_OUT ?? path.resolve(here, '../../Piru/Resources/Wardrobe');
const given = process.argv.slice(2).filter((a) => !a.startsWith('--'));

const sandbox = { console, Map, WeakMap, Math, Float32Array, Uint8Array, Uint16Array, Int16Array, Uint32Array, Int32Array, Geom };
vm.createContext(sandbox);
const source = ['core.js', 'pieces.js', 'view.js', 'fit.js'].map((f) => fs.readFileSync(path.join(here, f), 'utf8')).join('\n');
const opening = '(function(){\n"use strict";';
if (!source.startsWith(opening)) throw new Error('core.js no longer opens the wardrobe scope');
if (process.argv.includes('--check')) {
  const found = vm.runInContext(source + `\n;return reviewMotion(${JSON.stringify(given[0]?.split(',') ?? null)}); })()`, sandbox, { filename: 'wardrobe.js' });
  for (const f of found) console.log(`${f.id.padEnd(20)} ${f.what.padEnd(34)} ${String(f.size).padStart(6)}  worst: ${f.when}`);
  console.log(found.length ? `${found.length} places where motion makes a piece clip` : 'No piece clips into itself or the pill in any mood or reaction.');
  process.exit(found.length ? 1 : 0);
}
const result = vm.runInContext(source.replace(opening, opening + ' let RESULT;') + '\n;(' + collect.toString() + ')();\nreturn RESULT; })()', sandbox, { filename: 'wardrobe.js' });

fs.mkdirSync(out, { recursive: true });
fs.writeFileSync(path.join(out, 'wardrobe.json'), JSON.stringify(result.catalog) + '\n');
fs.writeFileSync(path.join(out, 'wardrobe.bin'), Buffer.from(result.bytes));
const c = result.catalog;
console.log(`${c.pieces.length} pieces, ${c.meshes.length} meshes, ${result.vertices} vertices, ${result.triangles} triangles, ${(result.bytes.length / 1e6).toFixed(2)} MB; ${c.pairs.length} pairs kept apart`);

// Runs inside the wardrobe's own scope: T, P, SKINS, dress and the rest are its names.
function collect() {
  const round = (x, n = 5) => { const v = +x.toFixed(n); return Object.is(v, -0) ? 0 : v; };
  // A skin made of markers: a material in one of these colors follows the skin in the app.
  const MARK = { top: 0x010000, bot: 0x020000, seam: 0x030000, heart: 0x040000, outline: 0x050000, line: 0x060000 };
  const marked = new Map(Object.entries(MARK).map(([k, v]) => [v, k]));
  SKINS.export = MARK;

  const meshes = []; const byGeometry = new Map(); const byContent = new Map(); const chunks = []; let size = 0; let vertices = 0; let triangles = 0;
  const put = (typed) => { const at = size; chunks.push(new Uint8Array(typed.buffer, typed.byteOffset, typed.byteLength)); size += typed.byteLength; const pad = (4 - (size % 4)) % 4; if (pad) { chunks.push(new Uint8Array(pad)); size += pad; } return at; };
  const pack = (x, y, z) => { const l = Math.hypot(x, y, z) || 1; const q = (v) => Math.round(Math.max(-1, Math.min(1, v / l)) * 511) & 1023; return (q(x) | (q(y) << 10) | (q(z) << 20)) >>> 0; };
  // One vertex is 16 bytes: position inside the mesh's own box and the place along the bend
  // (4 x Int16), the shading normal and the outline normal (10 bits an axis).
  function mesh(geo, smooth) {
    const known = byGeometry.get(geo); if (known !== undefined) return known;
    const p = geo.attributes.position; const n = geo.attributes.normal; const s = smooth.array; const us = geo.userData.us;
    geo.computeBoundingBox(); const lo = geo.boundingBox.min; const hi = geo.boundingBox.max; const mid = [0, 1, 2].map((a) => (lo.getComponent(a) + hi.getComponent(a)) / 2); const half = [0, 1, 2].map((a) => Math.max(1e-5, (hi.getComponent(a) - lo.getComponent(a)) / 2));
    const seen = new Map(); const ints = []; const index = []; const count = geo.index ? geo.index.count : p.count;
    for (let k = 0; k < count; k++) {
      const i = geo.index ? geo.index.getX(k) : k; const q = (v, a) => Math.round(((v - mid[a]) / half[a]) * 32767);
      const a = [q(p.getX(i), 0), q(p.getY(i), 1), q(p.getZ(i), 2), us ? Math.round(us[i] * 32767) : 0]; const b = [pack(n.getX(i), n.getY(i), n.getZ(i)), pack(s[i * 3], s[i * 3 + 1], s[i * 3 + 2])];
      const key = a.join() + '/' + b.join(); let at = seen.get(key); if (at === undefined) { at = seen.size; seen.set(key, at); ints.push([a, b]); } index.push(at);
    }
    const kept = []; for (let k = 0; k < index.length; k += 3) if (index[k] !== index[k + 1] && index[k + 1] !== index[k + 2] && index[k] !== index[k + 2]) kept.push(index[k], index[k + 1], index[k + 2]);
    if (ints.length > 65535) throw new Error('mesh too large');
    const buffer = new ArrayBuffer(ints.length * 16); const view = new DataView(buffer); ints.forEach(([a, b], i) => { a.forEach((v, j) => view.setInt16(i * 16 + j * 2, v, true)); view.setUint32(i * 16 + 8, b[0], true); view.setUint32(i * 16 + 12, b[1], true); });
    const content = new Uint8Array(buffer).join() + '|' + kept.join() + '|' + mid.concat(half).map((v) => round(v)).join(); let id = byContent.get(content);
    if (id === undefined) { id = meshes.length; byContent.set(content, id); meshes.push({ vertices: put(new Uint8Array(buffer)), indices: put(Uint16Array.from(kept)), count: kept.length, middle: mid.map((v) => round(v)), half: half.map((v) => round(v, 6)) }); vertices += ints.length; triangles += kept.length / 3; }
    byGeometry.set(geo, id); return id;
  }

  const PROPS = ['rx', 'ry', 'rz', 'px', 'py', 'pz', 's', 'sx', 'sy', 'vis']; const waves = Object.keys(WAVES); const reacts = Object.keys(REACTS);
  const linear = (c) => [round(c.r), round(c.g), round(c.b)];
  // ok() gives P3 under its transfer curve; a material is lit in linear light. A marker keeps its numbers,
  // so the app can find it and paint it the capsule's color.
  const linearize = (g) => { const seen = new Set(); g.traverse((o) => { const m = o.material; if (m && m.color && !m.userData.raw && !marked.has(m.color.getHex()) && !seen.has(m)) { seen.add(m); m.color.convertSRGBToLinear(); if (m.emissive) m.emissive.convertSRGBToLinear(); } }); return g; };
  // What a built piece looks like as data: its nodes parents first, what each draws, how each moves.
  function describe(root, roles) {
    const nodes = []; const id = new Map(); const materials = []; const materialID = new Map(); const draws = [];
    const visit = (o, parent) => {
      if (o.visible === false && !(roles && roles.has(o))) return; const me = nodes.length; id.set(o, me);
      const nd = { parent, at: [o.position.x, o.position.y, o.position.z].map((v) => round(v)), turn: [o.rotation.x, o.rotation.y, o.rotation.z].map((v) => round(v)), scale: [o.scale.x, o.scale.y, o.scale.z].map((v) => round(v)) };
      if (o.rotation.order === 'YXZ') nd.yxz = true; if (roles && roles.has(o)) nd.role = roles.get(o); nodes.push(nd); o.children.forEach((k) => visit(k, me));
    };
    visit(root, -1);
    root.traverse((o) => {
      if (!o.isMesh || !id.has(o)) return; const m = o.material; if (!materialID.has(m)) { materialID.set(m, materials.length); materials.push(m); }
      const d = { node: id.get(o), mesh: mesh(o.geometry, smoothAttr(o.geometry)), material: materialID.get(m) };
      if (o.userData.noOutline || m.transparent) d.plain = true; if (o.userData.confetti) d.confetti = true; if (o.renderOrder) d.order = o.renderOrder;
      const f = o.userData.flex; if (f) { d.node = id.get(f.r.parent); d.joints = f.r.J.map((j) => id.get(j)); d.pivots = f.r.at.map((v) => [round(v.x), round(v.y), round(v.z)]); }
      draws.push(d);
    });
    const motion = (root.userData.motion || []).filter((l) => id.has(l.n)).map((l) => {
      const e = { node: id.get(l.n), on: PROPS.indexOf(l.prop), moods: MOODS.map((k) => { const a = l.moods[k] || l.moods.calm || [0]; return [round(a[0] || 0), round(a[1] || 0), round(a[2] || 1), round(a[3] || 0), waves.indexOf(a[4] || 'sin')]; }) };
      if (l.react) e.react = [reacts.indexOf(l.react[0]), round(l.react[1]), round(l.react[2] || 0.9), round(l.react[3] || 1), round(l.react[4] || 0)]; return e;
    });
    return { nodes, draws, motion, materials };
  }
  const paint = (materials) => materials.map((m) => {
    const p = { color: linear(m.color) }; const key = m.userData.raw || m.userData.pill ? marked.get(m.color.getHex()) : undefined; if (key) { p.skin = key; p.color = [1, 1, 1]; }
    if (m.isMeshBasicMaterial) p.unlit = true; else { p.rough = round(m.roughness, 3); if (m.metalness) p.metal = round(m.metalness, 3); if (m.flatShading) p.faceted = true; if (m.emissiveIntensity && (m.emissive.r || m.emissive.g || m.emissive.b)) p.glow = linear(m.emissive).map((v) => round(v * m.emissiveIntensity)); }
    if (m.transparent) p.opacity = round(m.opacity, 3); if (m.side === T.DoubleSide) p.twoSided = true; return p;
  });
  // Rest pose: nothing may have been moved by a tick before it is written down.
  const built = (id, color, style) => { const d = P[id]; const K = MARK; const pill = buildPill(K, 'mauve'); const g = new T.Group(); d.build(g, K, pill, color, style); return linearize(g); };

  const pieces = Object.values(P).map((d) => ({
    id: d.id, slot: d.slot, name: d.name, pages: d.at, collection: collectionOf(d.id), hides: d.hides || [], colors: d.colors.map((c) => ({ name: c[0], swatch: swatch(c[1]) })),
    styles: d.styles.map(([sid, name]) => {
      const base = describe(built(d.id, d.colors[0][1], sid)); const paints = d.colors.map((c) => { const other = describe(built(d.id, c[1], sid)); if (other.materials.length !== base.materials.length) throw new Error(d.id + ' changes its parts with its color'); return paint(other.materials); });
      const box = boxIn(dress([d.id], { skin: 'classic', opt: { [d.id]: { s: sid } } }).parts[d.id]); const b = P[d.id] && dress([d.id], { skin: 'classic' }).parts[d.id].userData.bounds;
      const lo = [box.min.x, box.min.y], hi = [box.max.x, box.max.y]; if (b) { lo[0] = Math.min(lo[0], b[0]); lo[1] = Math.min(lo[1], b[1]); hi[0] = Math.max(hi[0], b[2]); hi[1] = Math.max(hi[1], b[3]); }
      return { id: sid || 'standard', name, nodes: base.nodes, draws: base.draws, motion: base.motion, paints, bounds: [...lo, ...hi].map((v) => round(v, 3)) };
    }),
  }));
  function swatch(k) { const p3 = (x) => [x.r, x.g, x.b].map((v) => round(v)); if (k.skin) return ['top', 'bot']; const a = Array.isArray(k.p) ? k.p[0] : k.a; const b = Array.isArray(k.p) ? k.p[1] : (k.b && !k.b.isColor ? k.b.a : (k.k || k.b || k.t || k.a)); return [p3(a), p3(b)]; }

  // The pill itself, with the parts of the face the app shows and hides by name.
  const pill = buildPill(MARK, 'mauve'); const roles = new Map(); pill.traverse((o) => { if (o.material) o.material.userData.pill = true; }); const f = pill.userData.face;
  f.open.forEach((o) => roles.set(o, 'open')); f.happy.forEach((o) => roles.set(o, 'happy')); f.sleepy.forEach((o) => roles.set(o, 'sleepy')); pill.userData.blush.forEach((o) => roles.set(o, 'blush'));
  const plainPart = (id, make) => { const versions = make.map((fn) => { const g = linearize(fn()); return describe(g, id === 'pill' ? roles : undefined); }); return { id, nodes: versions[0].nodes, draws: versions[0].draws, motion: versions[0].motion, paints: versions.map((v) => paint(v.materials)) }; };
  const parts = [plainPart('pill', [() => pill]), plainPart('zzz', [() => buildProps(false).zzz, () => buildProps(true).zzz]), plainPart('cup', [() => buildProps(false).cup, () => buildProps(true).cup]), plainPart('desk', [() => buildProps(false).desk])];

  const ids = Object.keys(P); const pairs = []; for (let i = 0; i < ids.length; i++) for (let j = i + 1; j < ids.length; j++) if (Fit.why(ids[i], ids[j])) pairs.push([ids[i], ids[j]]);
  const { export: _, ...skins } = SKINS; const sk = Object.entries(skins).map(([id, k]) => ({ id, ...Object.fromEntries(Object.entries(k).map(([n, v]) => [n, linear(new T.Color(v).convertSRGBToLinear())])) }));
  const looks = LOOKS.map(([name, list, colors]) => ({ name, pieces: list, colors: colors || {} }));
  const bytes = new Uint8Array(size); let at = 0; chunks.forEach((c) => { bytes.set(c, at); at += c.length; });
  const collections = COLLECTIONS.map((c) => { c.pieces.forEach((id) => { if (!P[id]) throw new Error(c.id + ' names a piece that does not exist: ' + id); }); return { id: c.id, kind: c.kind, pieces: c.pieces, scene: c.scene || null, icon: c.icon || null, opens: c.opens || null, closes: c.closes || null }; });
  RESULT = { catalog: { version: 1, waves, reactions: reacts, properties: PROPS, moods: MOODS, slots: SLOTS, skins: sk, pieces, collections, parts, looks, pairs, meshes }, bytes, vertices, triangles };
}
