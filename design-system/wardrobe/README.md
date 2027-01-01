# Piru's wardrobe

Everything Piru can wear: 43 pieces, their colors and styles, how each moves, and which cannot be worn
together. The rules a piece keeps are in the root `AGENTS.md` under "Piru's wardrobe".

| File | What it holds |
|---|---|
| `geom.mjs` | The geometry underneath: vectors and matrices, nodes, curves, and the mesh builders (sphere, torus, lathe, extrude, tube…) |
| `core.js` | The toolkit: shapes (`sweepGeo`, `sheetGeo`, `turned`), bending (`rig`, `flex`), motion (`move`, `WAVES`, `REACTS`), and the pill |
| `pieces.js` | Every piece, one `def(…)` each |
| `view.js` | Seats, looks, dressing the pill, and the Zzz, tea and desk props |
| `fit.js` | Which pairs cross, tested triangle by triangle in six moments of the animation |
| `export.mjs` | Writes `Piru/Resources/Wardrobe/wardrobe.json` and `wardrobe.bin` |

```bash
node design-system/wardrobe/export.mjs                     # needs only Node: no packages, no network
node design-system/wardrobe/export.mjs --check             # runs every piece through every mood and a reaction, two minutes
node design-system/wardrobe/export.mjs --check cap,bowtie  # only these pieces
pipeline/xc.py test -only WardrobeTests
pipeline/screenshots.py --screens wardrobe,tools --skins none --appearance both
```

## Adding a piece

1. `def(slot, id, name, pages, {colors, styles}, build)` in `pieces.js`. Units are the pill's: it is 0.5
   in radius and 1.9 tall, and its middle is the origin. Hats are built with `dome(…)`, whose origin is
   the center of the top dome, so a tilt keeps them hugging it.
2. Give it a seat in `SEATS` (`view.js`). Two pieces with one seat are never worn together.
3. Give it motion. `move(g, node, property, moods, reaction)`:
   - `property`: `rx ry rz` turn, `px py pz` move, `s sx sy` scale by a share, `vis` scale from nothing.
   - `moods`: `{calm: [pose, swing, speed, offset, wave], glad: …, sleepy: …, resting: …}`. A mood left
     out moves like calm.
   - `reaction`: `[kind, size, seconds, turns, delay]`.
   - For a chain, give each joint the same line with a later offset, so the bend travels.
4. Name it, and any new color, in `Piru/Views/Wardrobe/WardrobeNames.swift`, and translate the names
   (`AGENTS.md`, Localization).
5. Run `--check`: it names every part that folds through itself, meets another part of the piece, or sinks
   into the pill while it moves, and the moment it is worst. It should print none.
6. Export, run the tests, and look at it: front, side, back, on white, in the dark, and asleep.

`pages` is how many Diary pages a piece takes on the earned track. A piece listed in one of `COLLECTIONS` (`view.js`)
is off the track: a `pro` collection comes with Piru Pro, a `shop` or `season` collection is sold whole, and its
`pages` is unused. A piece is in one collection at most, and the crown and the halo stay on the track.

`geom.mjs` keeps every operation in its order: a reordered sum moves a float32 by one ulp, and `wardrobe.bin`
changes though nothing looks different. A new mesh builder goes there, and pieces use only what it has.

The nodes `move` names, the materials and the parts must be the same in every color of a piece: the export
stores the shape once per style and only the paint per color.
