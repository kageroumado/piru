# Piru's wardrobe

Everything Piru can wear: 43 pieces, their colors and styles, how each moves, and which cannot be worn
together. The rules a piece keeps are in the root `CLAUDE.md` under "Piru's wardrobe".

| File | What it holds |
|---|---|
| `core.js` | The toolkit: shapes (`sweepGeo`, `sheetGeo`, `turned`), bending (`rig`, `flex`), motion (`move`, `WAVES`, `REACTS`), and the pill |
| `pieces.js` | Every piece, one `def(…)` each |
| `view.js` | Seats, looks, dressing the pill, the outline |
| `fit.js` | Which pairs cross, tested triangle by triangle in six moments of the animation |
| `export.mjs` | Writes `Piru/Resources/Wardrobe/wardrobe.json` and `wardrobe.bin` |

```bash
node design-system/wardrobe/export.mjs            # fetches three.js r149, or pass its path
node design-system/wardrobe/export.mjs --check    # runs every piece through every mood and a reaction, two minutes
pipeline/run-tests.sh -only WardrobeTests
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
   (`CLAUDE.md`, Localization).
5. Run `--check`: it names every part that folds through itself, meets another part of the piece, or sinks
   into the pill while it moves, and the moment it is worst. It should print none.
6. Export, run the tests, and look at it: front, side, back, on white, in the dark, and asleep.

`pages` is how many Diary pages a piece takes. Pieces not in `FREE` (`view.js`) are on Piru Club's part of the track.

The nodes `move` names, the materials and the parts must be the same in every color of a piece: the export
stores the shape once per style and only the paint per color.
