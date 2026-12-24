# `pipeline/` — substance data processing

Piru's data pipeline combines external records and per-compound corrections into a SQLite database with source attribution and per-field priority. It also exports reviewable snapshots and audits competing claims. Inputs live in [`data/`](../data/); the app reads [`Piru/Data/piru-substances.sqlite`](../Piru/Data/).

<details>
<summary>Source resolution, data gates, and pipeline reference</summary>

## Layout

```
pipeline/
├── build.sh      The ordered, invocable build manifest — start here
├── fetch/        Ingesters that pull from external sources
├── enrichment/   LLM-driven deep-pharma research workflow
├── build/        Produces the bundled SQLite + validates the curated layer
└── audit/        After-the-fact inspection + comparison tools

screenshots.py    Captures every app screen on the simulator, per language and
                  skin, into Store/shots/ (see "Screenshots" in ../AGENTS.md)
```

## Curated data

Hand-curated substance data lives in [`../data/curated/substances/`](../data/curated/substances/)
as **one JSON file per compound** (`<slug>.json`, where `slug == slugify(name)`).
A file is either a **full definition** (compounds the scrapers miss — RCs,
peptides) or an **override-only** record (just the fields we adjust on a scraped
substance — a popularity score, a display-name, a category correction, CJK search
aliases, a dose-basis fix). There is no separate overlay/override file and no
in-code curation dict: one file fully describes one substance.

- Schema: [`../data/curated/substances.schema.json`](../data/curated/) (editor support).
- **Cite a number where the number is, not on the substance.** The `sources`
  array is substance-level provenance; it does not cite any particular value.
  A per-fact citation is a sibling field — `halfLifeSource` next to
  `halfLifeMinutes`, and the same pattern elsewhere — and that is what the
  citation gates can actually check. Adding another URL to `sources` looks like
  citing the number and is not.
- A curated `description` paragraph lists the works it states its facts from in
  `descriptionReferences`; the first citable one is the description row's
  citation, the same rule `mechanismOfAction.references` follows.
- Enforced validator: `build/validate_curated.py` (stdlib, build-consistent route
  normalisation). Run before every build; CI/test gate via `tests/test_sqlite.py`.
- `build/sqlite.py` ingests this directory **directly** as the `piru-curated`
  source, FIRST — so curated chemical identifiers win the COALESCE and a curated
  category beats a later tag-promotion. (The Swift collector also reads the dir,
  but any `piru-curated` rows it leaves in `sourced-substances.json` are ignored.)

### Curated files beside `substances/`

Facts that are not *about one compound* live in their own file at the root of
`data/curated/`, one per concern, each read by a single ingester in `sqlite.py`.
Names resolve by canonical name **or alias**, so a file can use the name a reader
would recognise (`MDA`) rather than the canonical row
(`3,4-Methylenedioxyamphetamine`); an unresolved name is counted as `unmatched` in
the build's line for that step, so a permanently-unmatched entry is a signal to
fix, not noise to tolerate.

| file | table | what it decides |
|---|---|---|
| `class-reference-compounds.json` | `class_reference_compounds` | the recognisable peers a comparison is drawn against — a binding axis's labels, the benzo duration ladder's rungs |
| `half-lives.json` | `half_lives` | elimination half-lives verified against the paper they cite; written by `audit/halflife_from_primary.py --write`, never by hand |
| `class-representatives.json` | `class_representatives` | the per-class PK stand-in the tolerance fallback models a PK-less substance as |
| `substance-flags.json` | `substance_flags` | booleans an engine reads and nothing renders |
| `regional-names.json` | `regional_names` | which spelling of a name to display in which regions |
| `localized-names.json` | `localized_names` | the title a substance takes in each app language (es, zh-Hans, zh-Hant); the app also searches by it |
| `opioid-mme.json` | `opioid_mme` | oral morphine-milligram-equivalent factors, and which opioids must never be converted |
| `interaction-rules.json` | `interaction_rules` | which class pairs interact and how badly; ingested ahead of TripSit's matrix so a curated verdict wins the pair |
| `substance-interaction-classes.json` | `substance_interaction_classes` | the interaction class a name carries, overriding its category |
| `category-interaction-classes.json` | `category_interaction_classes` | the interaction class each category falls back to |
| `tolerance-modulation.json` | `tolerance_modulation` | which receptor class, while onboard, slows another's tolerance development |
| `enzyme-modulators.json` | `enzyme_modulators`, `pharmacology_matchers` | which drugs and lifestyle contexts inhibit or induce a clearing enzyme |
| `combination-metabolites.json` | `combination_metabolites`, `pharmacology_matchers`, `metabolism.conditional_combination_id` | which drug pairs react to form a third active species |
| `withdrawal-bands.json` | `withdrawal_timing_bands`, `withdrawal_acting_class` | the discontinuation onset/peak windows, and which band a named benzodiazepine belongs to |
| `taper-interventions.json` | `taper_interventions` | what the trial literature found for each intervention tried alongside a taper |
| `by-volume-dosing.json` | `by_volume_dosing`, `drink_presets` | which substances are dosed as concentration × measured volume, the density that converts it, and the tappable presets |
| `zero-order-kinetics.json` | `zero_order_kinetics` | which substances clear at a fixed mass-per-time, and the Vmax/ka the dose-scaled curve is drawn from |
| `alias-kinds.json`, `brands.json` | `aliases` | alias provenance, brand flagships |
| `dosewiki-ids.json` | — | which Piru substance each dose.wiki article is about, or an explicit `null` with the reason. See [dose.wiki](#dosewiki) |
| `drug-classes.json` | `substances.drug_class` | normalized antidepressant subclass (SSRI/SNRI/NRI/…), not the interaction class |
| `class-mechanisms.json` | `mechanisms_summary`, `bindings` | the eight class-level receptor profiles that say something their own summary does not (a tricyclic's H1/M1/α1, a barbiturate's AMPA/kainate). Written only where the substance has no measured row for that target, uncited, marked `class-level generalisation` in `notes` — see the file's `_meta.rule` and the gate in `tests/test_sqlite.py` |
| `mechanism-lines.json` | `mechanisms_summary` | one sentence, target + action, for each Pyrls medication no curated mechanism covers. Gated by `pipeline/audit/claim_language.py` (no treatment, efficacy, dosing, safety or second-person language) |
| `row-citations.json` | `citation_id` on any per-row table | the citation for a row whose own input names none, checked against the row before it lands. See [Row citations](#row-citations) |

Adding one is: a path read in the ingester, DDL in `SCHEMA_SQL`, a method on
`Build`, a call + `print` in `main()`, the table in the build-report row-count
list, and a declaration in `audit/data_surfaces.json` so it cannot be built and
silently never rendered.

## End-to-end flow

```
  PsychonautWiki API ─► fetch/psychonautwiki.py ─► data/sources/psychonautwiki.json ─┐
  substance.wiki     ─► fetch_drug_community.py  ─► data/sources/drug-community.json  │
  TripSit/Wikidata/PubChem/Erowid/DEA ─► fetch/collector (Swift) ──────────►          │
                                          data/intermediate/sourced-substances.json   │
                                                                                      ▼
  data/curated/substances/*.json  ──────────────────────────────────────────►  build/sqlite.py
  (hand-curated; validated by                                                    (ingest order: curated
   build/validate_curated.py)                                                     FIRST, then web sources,
                                  data/enrichment/raw/*.json  ─────────────────►  PW, drug.community,
                                  (agent-swarm research)                          enrichment, external
                                  /tmp/piru-extract/*.json  ───────────────────►  extracts; then promote,
                                  (Pyrls/MedTAP/NPS/benzos,                        dedup, classify)
                                   via fetch/brushers/extract.py)                          │
                                                                                          ▼
                                              Piru/Data/piru-substances.sqlite  ← app ships this
                                              Piru/Data/manifest.json
                                              data/snapshots/build-report.md
                                                                                          │
                                                                          build/snapshots.py
                                                                                          ▼
                                              data/snapshots/substances.{json,csv}  ← humans read this
```

`snapshots.py` reads the built SQLite and orders records by canonical name. Regenerate and commit snapshots with each database rebuild.

## Running the pipeline

From the repo root, use the ordered manifest:

```bash
pipeline/build.sh          # fast: validate curated → build SQLite → snapshots → tests
pipeline/build.sh full     # also re-run upstream scrape/extract first (network + datasources)
```

`full` takes about an hour, most of it PubChem's rate limit, and needs
`defusedxml` for the PubMed step (`pip install defusedxml`). Every lookup it
refreshes merges into its committed snapshot, because each one queries the
built database for what is still missing and would otherwise write only that. The
same merge means a refresh never revokes an entry: once a correction is applied
the database reads as consistent, so a wrong one has to be deleted from its
snapshot by hand.

`build.sh` is the source of truth for the steps and their order; it just
invokes the per-step scripts (`fetch/psychonautwiki.py`, the Swift collector,
`fetch/brushers/extract.py`, `build/validate_curated.py`, `build/sqlite.py`,
`build/snapshots.py`, `tests/test_sqlite.py`). Each is runnable standalone from
the repo root with no arguments.

Most curation changes only touch `data/curated/substances/` — for those, the
fast path is enough (it's offline and reproducible from committed inputs). A
`full` run is only needed when upstream external data has actually changed; it
requires network and `~/Developer/piru-data`.

After a build, commit changed inputs, `Piru/Data/manifest.json`, and generated snapshots. The SQLite database is gitignored; publish it with `pipeline/publish-db.sh` before pushing the manifest. Keep raw `piru-data` files and `/tmp/piru-extract` outside the repository.

## Sub-pipeline overviews

### `fetch/`
- **`psychonautwiki.py`** — paginated GraphQL crawl of psychonautwiki.org;
  writes `data/sources/psychonautwiki.json`.
- **`product_codes.py`** — the barcode registries the box scanner resolves
  against: the openFDA NDC directory bulk download (US, public domain) and
  ANSM's BDPM files (FR, Etalab open licence), filtered to single-ingredient
  products whose active folds onto a known name; writes
  `data/sources/product-codes-openfda.json` + `product-codes-bdpm.json`.
  `build/sqlite.py::build_product_codes` maps them onto the built alias table
  into `coded_products` + `product_codes` (GTIN-14 keyed). Shared GTIN/name
  primitives live in `pipeline/product_codes.py`.
- **`dosewiki.py`** — dose.wiki's public API (CC0 1.0); writes
  `data/sources/dosewiki.json` + `.meta.json`. See [dose.wiki](#dosewiki).
- **`brushers/freeodwiki_extract.py`** — parses a clone of FreeOD Wiki
  (`SalviaSWC/FreeODwiki`, CC BY-SA 4.0, kept at `../piru-data/freeodwiki`) into
  `data/sources/freeodwiki.json`. It skips a page whose content is another page's
  article, and merges English from `data/sources/freeodwiki-en.json`.
- **`data/sources/freeodwiki-en.json`** — the English layer for FreeOD's Chinese
  pages. A description is PsychonautWiki's own lead prose where PsychonautWiki
  covers the substance (refreshed by `brushers/freeodwiki_translate.py`), and
  otherwise a machine translation in PsychonautWiki's register. Each translation
  records the hash of the Chinese it was made from; the extractor applies it only
  while that Chinese is unchanged and prints every field that needs a new one.
- **`brushers/extract.py`** — extracts the four out-of-repo datasets
  (`~/Developer/piru-data`: TripSit-benzos, MedTAP, NPS DataHub,
  Pyrls) into `Substance`-shaped JSON written to `/tmp/piru-extract`
  (out of repo). `build/sqlite.py` ingests those directly. `_common.py`
  holds the shared category/route/dose parsing helpers.

`audit/cited_identifiers.py` exports cited paper identifiers. Keep fetched papers in a cache outside this repository; see [Researching a claim](#researching-a-claim).

### `enrichment/`
LLM-assisted research used to fill gaps external sources don't cover
(receptor affinities, primary-literature citations, class-context).

1. **`build_groups.py`** — partitions every substance in
   `data/intermediate/substances-bundled.json` into mechanism-class
   groups. Writes `data/enrichment/groups/<group-slug>.json`.
2. **(External)** — each group is handed to an LLM agent along with the
   prompts in `prompts/system.md` (general agent) or `prompts/kimi.md`
   (Kimi-specific). Each agent writes its output to
   `data/enrichment/raw/<group-slug>.json`.
3. **`merge.py`** — merges all `raw/*.json` into three gitignored files for
   inspection by hand (`merged.json`, `class-context.json`, `coverage.csv`).
   The SQLite build reads `raw/*.json` directly.

### `build/`
- **`validate_curated.py`** — stdlib validator for `data/curated/substances/`.
  Catches the silent-failure modes (bad enums, inverted dose ranges, protocol
  dosing with no frequency, duplicate compounds across files, slug/filename
  drift, out-of-range popularity). Run before every build; importable as
  `validate_dir()`. Exits non-zero on any error.
- **`sqlite.py`** — the main build script. Ingests the curated dir first, then
  every web/enrichment/external source, resolves per-field priority, writes
  `Piru/Data/piru-substances.sqlite` + `manifest.json` +
  `data/snapshots/build-report.md`.
- **`dose_gates.py`** — deletes dose and duration rows that fail a rule after
  every source has ingested: a tier above the ceiling of a microgram-dosed class
  (`data/curated/dose-class-gates.json`), a tier reaching a cited toxic dose
  (`data/curated/toxic-dose-floors.json`), a phase under a minute on a route
  that has to absorb, a ladder ten times from three other sources, and any
  shipped text cell carrying a foreign script. Every deletion is written to
  `data/snapshots/dose-gate-report.md` (+ `.json`). See
  [Gates and corrections](#gates-and-corrections).
- **`snapshots.py`** — GitHub-friendly mirror at `data/snapshots/`, generated
  FROM the built SQLite (resolved + deterministic), so it reflects exactly what
  the app ships.
- **`tests/test_sqlite.py`** — dose-string parsing regressions, curated-file
  validation (incl. synthetic edge cases), and end-to-end invariants on the
  built database (categories, dedup, dose ceilings, curated-override
  resolution, citations). Run with `python3 pipeline/build/tests/test_sqlite.py`.

### `audit/`
- **`compare_to_pw.py`** — compares resolved DB values to PsychonautWiki
  (our high-trust reference) and flags divergences. Output:
  `data/snapshots/pw-divergence.md`.
- **`compare_to_drugbank.py`** — cross-checks the resolved DB against the
  DrugBank XML release in `~/Developer/piru-data` (verification only — no
  DrugBank data ships; its license restricts redistribution, so the output
  stays in the gitignored `data/snapshots/verification-dump/`). Flags
  half-life divergences, InChIKey/CAS identity conflicts, and emits a
  research work-list of half-life gaps with the PubMed ids DrugBank cites —
  seeds for the [Researching a claim](#researching-a-claim) ladder, never
  values to copy. First run builds a compact cache
  (`~/Developer/piru-data/drugbank-extract.json`) from the 1.6 GB XML;
  `--re-extract` rebuilds it after a new DrugBank drop. Settled questions are
  recorded in `data/curated/drugbank-adjudications.json` — a divergence where
  ours was verified against a primary source, or a substance with no honest
  single half-life — so each run reports only NEW work; the counts it suppresses
  are always printed, and `build/tests/test_drugbank_adjudications.py` fails if
  an entry goes stale. Beyond half-lives it checks **coverage the app depends
  on**: an enzyme DrugBank calls the substance a substrate of that no
  `metabolism` row names (the modulator catalog — grapefruit/CYP3A4,
  smoking/CYP1A2 — is joined against that table, so a missing row silently
  removes the card with no empty state to notice), a CYP2D6 substrate with no
  `pharmacogenetics` row (an empty Genetics section), and metabolites named by a
  DrugBank reaction that no row carries.
- **`halflife_from_primary.py`** — walks that work-list end to end. For every
  substance with no `half_lives` row whose DrugBank record cites a PubMed id, it
  reads the cited paper (local `papers` cache first, Europe PMC's abstract or OA
  full text when no copy could be got) and compares what the paper states with
  what it was cited for. A paper that independently states a consistent value
  yields a row carrying **the paper's** number and **the paper's** citation;
  everything else stays on the work-list with the reason. `--write` merges the
  resolved rows into `data/curated/half-lives.json`.

  The value has to sit in the half-life's own clause — after the words, before
  whatever names another parameter — and the sentence must be about a person
  taking the drug itself under no special condition. Reading every quantity in
  the sentence instead put a Tmax, a sampling window, a rat study and a monkey's
  response duration into the first run's output, all of them agreeing with
  DrugBank to within a quarter. **Read the quoted sentence on every row before
  committing it**: agreement with DrugBank means the two sources say the same
  thing, not that either says what you asked.
- **`dump_substance_library.py`** — emits the by-category text dumps
  that live in `data/snapshots/by-category/`.
- **`dump_for_verification.py`** — emits richer per-substance dumps
  suitable for parallel human or LLM review. Output is gitignored under
  `data/snapshots/verification-dump/`.
- **`adjudicate.py`** — scores every source's claim about every comparable
  number and says which are probably wrong. See
  [The adjudicator](#the-adjudicator) below.
- **`upstream_report.py`** — writes the defect report one source's maintainer
  can act on (`dosewiki`, `drug.community`): rows that contradict themselves,
  values the other sources contradict (from the adjudicator), rows Piru refuses
  and why. Output under `Specs/evidence/upstream-reports/`. See
  [Gates and corrections](#gates-and-corrections).
- **`source_link_check.py`** — checks that every per-substance source link in
  the app lands on a page about that substance. It builds the same URL the app
  builds (mirroring `AppSources.swift` and `SubstanceSourceLinks.swift`), then
  rejects the site root, the host's soft-404 page, and pages that never name
  the substance. `validate_links.py` only checks that a URL resolves, so this is
  the check that catches a link quietly pointing at the wrong page. Run it
  before a release and after any change to a source's URL builder or slugs.
  ```bash
  python3 pipeline/audit/source_link_check.py                     # full online run, refreshes the cache
  python3 pipeline/audit/source_link_check.py --source freeodwiki # one source
  python3 pipeline/audit/source_link_check.py --gate              # offline: static audit + cached verdicts
  ```
  `--gate` makes no network calls. It fails on a provable homepage fallback
  and on any BROKEN or NO_MENTION verdict stored in
  `data/sources/source-page-cache.json` for a link the current database still
  ships, so its answer is only as fresh as the last full run. MISSING_SLUG and
  UNVERIFIABLE are reported but never fail it.

  PsychonautWiki and TripSit links use each source's own page name, which the
  build stores in `substances.psychonautwiki_page` and `substances.tripsit_slug`;
  Piru's canonical name often differs from it.

## The adjudicator

`audit/adjudicate.py` compares source claims for individual substances, routes, and fields, exposing disagreements that a source ranking alone can hide.

```bash
python3 pipeline/audit/adjudicate.py                       # everything, ~4s
python3 pipeline/audit/adjudicate.py --top-substances 100  # the popular end
python3 pipeline/audit/adjudicate.py --column binding --min-prob 0.7
python3 pipeline/audit/adjudicate.py --substance Morphine
python3 pipeline/audit/adjudicate.py --source freeodwiki
```

Offline and deterministic; it reads the built SQLite, `data/sources/chembl-cache.json`,
RDKit, and the dose.wiki records, and writes to the gitignored `data/adjudication/`.
**It decides nothing** — the output is evidence for a resolution table a human
writes, and nothing in the build reads any of it.

### What it computes

A **cell** is one comparable quantity for one substance: a dose band bound per
(route, salt, isomer, dose context), a duration phase bound, a half-life, a
binding measure per (target, Ki/EC50/IC50), or a chemical identifier. Every
source that has a value for that cell is one claim, alongside four virtual ones
for chemistry — Piru's stored column, RDKit recomputed from Piru's own SMILES,
the ChEMBL cache joined on connectivity block, and dose.wiki joined by Piru row
id through `Specs/evidence/dosewiki/mapping.json` (never by name).

Per cell:

| | |
|---|---|
| **clusters** | One source is one vote, however many rows it carries — two rows from one source fold together and their spread becomes `within_source_disagreement` on that source, so a source disagreeing with itself can never outvote the sources agreeing with each other. Two dose.wiki *articles* claiming one Piru row stay two claims: that is a disagreement about which molecule the row is. Values agreeing to within a tolerance are *one* claim several sources repeat. Copying is the dominant failure mode here — freeodwiki and dose.wiki both carry PsychonautWiki's ladders verbatim — and counting copies as votes is how one upstream error becomes a majority. A source **derived** from another (`source_dependencies`: rdkit-smiles ← piru-stored) joins its parent's cluster whatever it says, so Piru cannot corroborate itself; where the two disagree that is `inchikey_smiles_mismatch` on Piru's row. `evidence_level` counts clusters, not values. |
| **consensus** | Weighted median over clusters; each cluster votes once plus a small increment per repetition. |
| **reliability** | Per source, per column, iterated: uniform start → outlier rate against the consensus → weight → new consensus, five rounds. Counted only over cells whose consensus **two or more sources stand behind** — in a bare standoff whichever side the median lands on is an artifact of the weights being fitted. `pinned_weights` holds a source's weight fixed afterwards (piru-curated: its job is to override a consensus that copied a wrong number, so distance from that consensus measures its purpose, not its reliability); the derived weight and raw rate are reported beside the pin. Reported in `sources.json`. This is the number that replaces the ranking. |
| **class prior** | The log-normal spread of the same column across the substance's class peers, leave-one-out, as a robust z. Cascades class context → drug class → interaction class → category. A compound with no class, or a class of one, gets **no** signal and the cell says `no_class_signal` rather than inventing one. A peer only counts toward `min_class_members` when its own consensus rests on more than the sources arguing in *this* cell: heroin's intravenous come-up has five classical-opioid peers, three of them a number drug.community published alone, and a prior fitted on those rules for drug.community against the two sources contradicting it. Below the floor the cell says `class_signal_thin` and the prior scores nobody. |
| **consistency** | What one row says about itself: ladders that stop rising, ranges that run backwards, `min == max`, a route ordering that needs more drug the more direct it gets (`dose_sanity.ROUTE_RANK`), ratios that are exactly 10x/100x/1000x, a qualifier hidden in a unit string, an InChIKey that disagrees with its own SMILES, a CAS check digit that does not check, a therapeutic ladder outranking a recreational one. |
| **basis** | Two claims can disagree because they are not counting the same thing. `unit_basis_mismatch` fires where the stored unit strings differ (psilocybin mushrooms: 2.5 `g` of dried fruiting body against 2.5 `mg` of psilocybin) or where a preparation is being compared against its `active_ingredient_substance_id` molecule. It suppresses `log_delta`, the slip features and the class prior for that cell — the ratio is the unit factor and says nothing about anyone's arithmetic — and flags the cell so the unit gets settled rather than a number picked. `assay_context_differs` names the systems when `species`/`assay_system` disagree across binding claims (MDMA's DAT EC50 is 22,000 nM human-recombinant and 51.2 nM rat-synaptosome, and both are right). |

### How to read P

`P` is a weighted logistic over those features — an ordering, not a frequency.
Read it with `evidence_level`, always:

- **P ≥ 0.9** — several independent sources and this one is far from all of them,
  or it contradicts itself outright. Fix the data.
- **0.5 ≤ P < 0.9** — the `needs_manual` band. Look at it.
- **`unresolved_disagreement` at any P** — claims that disagree, no corroborated
  majority, nothing in the data breaking the tie. Every value in such a cell is
  scored *identically*: the source-level features are equalized, because a
  reliability weight is a prior about a source and not evidence about this
  value, and letting it break the tie would manufacture a verdict out of an
  average. Neither side is suspect on its own; the *cell* needs a person.
- **P < 0.5 with `single_value` or `unanimous`** — one independent claim. A low P
  here means "nothing contradicts it", which is not the same as "it is right".

`data/adjudication/summary.md` is the readable overview, `sources/<slug>.md` is
one source's probable errors with the competing values beside them, and
`calibration-top100.md` is a worksheet: every flagged cell among the 100 most
popular substances, with a blank verdict column.

**The top 100 is by `substances.popularity`, which is English-Wikipedia
pageviews.** A substance with no chemical article scores 0 — Zolpidem, A-PVP and
alpha-PHP among them — so the worksheet is the 100 most *documented*, not the
100 most used, and 261 real substances are invisible to it. Their cells carry
`popularity_missing` and `summary.md` counts them; reach them with `--substance`.

**dose.wiki enters twice, never at once.** While the ingest has not landed it is
the virtual `dosewiki-api`, read from the evidence records. Once a substance has
`dosewiki` rows in the DB, the virtual claims for that substance and column are
skipped — the same claim read a second way is not a second opinion. Chemistry
keeps the virtual source either way: the ingest fills gaps only, so the DB never
carries dose.wiki's competing identifiers.

### How to calibrate

Every weight and threshold lives in `audit/adjudicator_weights.json`, and every
feature that fired is written next to its probability in `cells.jsonl` (a
feature absent from that object is zero). So calibration is:

1. Fill in the verdict column of `calibration-top100.md` by hand.
2. Edit numbers in `adjudicator_weights.json` — `features` for the logistic
   weights, `bias` for where the whole distribution sits, `thresholds` for when
   `needs_manual` fires, `clustering.relative_tolerance` for what counts as a
   copy, `class_prior.min_members` for how small a class may be and still speak,
   `source_dependencies` for which source is computed from which, and
   `pinned_weights` for a source the iteration should not judge. A feature
   weighted **0.0** is explanatory: emitted, named in `why`, moving no
   probability.
3. Re-run and compare. Never edit `adjudicate.py` to change a verdict: the code
   computes features, the file decides what they are worth.

`binding_target_map.json` normalizes receptor names before comparison. Regenerate it with `--write-target-map` after adding binding rows. The shared normalizer in `pipeline/target_names.py` writes `bindings.target_base`; the tolerance engine uses that key to count one contributor per receptor per dose.

## dose.wiki

`dose.wiki` is a CC0 encyclopedia compiled from ten reference sites —
PsychonautWiki, TripSit and Erowid among them — with an editorial merge on top
and a first-pass prose review recorded per article as `expert_reviewed`. It leads the
community sources in `SOURCES`, below Piru's editors and the published
literature, because a defect reported there is corrected upstream within days.
Users can reorder it like the other community sources.

**The fetch decides what may be stored** (`fetch/dosewiki.py`). The projection is
an allowlist. One exclusion is load-bearing because a snapshot committed to this
public repo is a redistribution of whatever is in it: the `interactions` /
`reagent_testing` fields carry TripSit's and ProtestKit's terms rather than
dose.wiki's and may never reach `data/sources/`. Drafts (`priority: low`,
withheld from dose.wiki's own export and almost all unreviewed) are fetched and
keep their `priority`; the gates below keep them to identity and links. `build/tests/test_dosewiki.py` walks the whole file asserting no
blocked or dropped key survives at any depth.

**The join is hand-reviewed and structural** —
`data/curated/dosewiki-ids.json`, seeded from an InChIKey/CAS comparison of all
577 articles against the catalog. Drafts are joined the same way: a draft whose
structure no Piru substance shares, or that gives no structure at all, is left
unmapped with the reason. `name` is what the ingest resolves (a
`substance_uid` is assigned long after ingest), and `substance_uid` is checked
against `substance-ids.json` so a rename cannot silently move a join. A slug the
file does not decide **fails the build**: joining a dose.wiki article by name
alone put its *2C-B* page onto *bk-2C-B*, a different molecule, and nothing in a
value comparison can see that.

**What `ingest_dosewiki` writes**, and the gate on each:

| written | gate |
|---|---|
| `substances` chemistry — SMILES/InChIKey/CAS/formula/MW/IUPAC | any article, drafts included. Into a column that is NULL or empty at ingest; and, after the PubChem reconciliation passes, *over* a Piru row that contradicts itself — a key its own SMILES does not recompute to, a salt stored as the parent, a CAS that fails its check digit — when dose.wiki's consistent record names the same skeleton (`dosewiki_identity_corrections`; every write is listed in the build report). The InChIKey is recomputed with RDKit and must equal the stated one; a structure another substance already carries is refused (dose.wiki gives a plant its active molecule's structure); two stated stereo layers that disagree are counted and left to a person |
| `aliases`, `substances.dosewiki_slug` (the page link) | any article, drafts included. Draft pages are public on dose.wiki |
| `dose_ranges`, `durations`, `half_lives` | `expert_reviewed`. `moderate` → `common`; both micro signs fold to `µg`; `come_up`/`after_effects` → `comeup`/`afterglow`; `dose_context = recreational`; the half-life is written only where neither `half_lives` nor `pk_routes` has one |
| `bindings` | `expert_reviewed`, a stated Ki/EC50/IC50 with a unit (never a `<`/`>` threshold), an action mapped explicitly from `tag`/`efficacy`, and an inline `[cite:…]` resolving to a DOI or PMID. `confidence = LOW` |
| `descriptions` | `expert_reviewed`, after `prose.enforce_voice`, skipped if the banned phrase survives |

Two refusals have their own reason. An action that maps to nothing leaves the row
out rather than falling back to `modulator` — that fallback un-classifies a
substance. And a monoamine-transporter row whose measure disagrees with its
action (a releaser reported as a Ki) is dropped rather than re-filed, because the
label is the whole claim about which experiment produced the number.

`add_category` refuses `dosewiki` outright, the same way it refuses
`drug.community`: category is what the interaction engine keys on.

### Per-field source priority

One source order for every field is an average, and a source can be excellent
at one field and poor at another. `source_field_priority(field, source_id,
priority)` is how the build says so per field. It is written from
`SOURCE_FIELD_PRIORITY` in `build/sqlite.py`, which declares each override as
*"directly beneath `<anchor>`"* and stores the anchor's position plus one, with
the reason beside it. A source with no row keeps its position; a tie falls back
to the ordinary order; the user's reordering moves the others around the fixed
rank.

Three fields consult it, each through its own resolver in
`SubstanceReadModel` (`descriptions`, `doses`, `durations`), so a row moves
exactly the field it names and a resolver has to join the table deliberately.
The rows today:

| field | source | beneath | why |
|---|---|---|---|
| `descriptions` | dosewiki | piru-curated | a reviewed summary written for its article beats a copied wiki lead and machine-translated Chinese |

The substance.wiki duration importer retains every full or partial timing entry
(`duration_curves`), every study timeline (`duration_studies`) and every typed
duration chart (`duration_charts`) in `drug_community_timelines`, one row each,
with `kind` `duration_curve`, `partial_duration_curve`, `duration_study` or
`duration_chart`. Each row preserves the original entry, source route/formulation,
notes, citations, source profile digest, and position in a hash-bound snapshot.
Duplicate routes stay distinct. The fetch metadata binds the local file digest
to the immutable release and records the digest of every dataset it verified.

These are reference timelines, displayed separately from `DurationProfile`:
legacy start/end fields do not establish compatible clock origins, unknowns stay
unknown, and neutral after-effects are not positive afterglow. No inferred phase
lengths enter the session model. Study means, standard deviations and participant
ranges retain their stated context; a maximum-response time is not a plateau.
Source exceptions stay attached to reference rows. Whole-source refreshes remove
withdrawn entries, and source-disabled readers return no reference rows.

Typed charts (`drug-community-duration-chart/1`) come in two kinds, and the API
contract says neither is a personal duration input. A `subjective_effect` chart
carries its `evidence` class (`published_timing`, `anecdotal_timing`,
`extrapolated_timing`); an extrapolated one adds a `hypothesis` block
(`extrapolated_not_validated`, per-phase confidence, attribution), and its
`visualization` is a schematic whose intensity was never measured. A
`plasma_concentration` chart is a `parameterized_model`: a one-compartment curve
of the parent drug in plasma from a stated t_max and half-life, a different
quantity from felt effects. The importer stores both verbatim, limitations,
sources and assumptions included, and the detail page labels each by its
evidence class. None of their numbers reach `durations`, `half_lives` or the
effect curve. An unknown chart version or kind fails the build.

The profile's `half_life` and `duration` fields are prose, including explicit
unknowns ("No applicable human elimination half-life was verified"). The build
parses neither: `duration` is kept beside each reference row as published, and
`half_life` is not read. A profile whose `legacy_intensity_spectrum_policy` has
`status: excluded` gets no spectrum levels or reported effects from the
`intensity-spectra` dataset, because the source itself withdrew that spectrum.

Run `python3 pipeline/build/tests/test_drug_community_timelines.py` for the real
importer/SQLite/prose-pass regressions. `WikiTimingRecordTests` and
`WikiTimingReadModelTests` belong to the native Piru test suite and are also
exposed by the `WikiTimingTests` target in `android/PiruCore`. On Linux, testing
that package can also build the separate smoke executable; a failure in its
Foundation predicate macros is not a result for the timeline tests.
A release still requires a complete database rebuild, the matching published DB
and manifest, and native UI verification on the supported app platforms.

The same snapshot can carry `dosages.dose_bands` with schema
`drug-community-dose-bands/1`. The importer retains the complete original model
in `drug_community_dose_references`, one row per source profile, with its profile
and snapshot digests and verified release ID. Older snapshots without this field
create no reference row. A source refresh replaces all these rows, including
withdrawals and removals; merged substance identities retain their separate
source profiles. An unsupported schema, status, group or amount fails the build.

These bands are published reference material, displayed independently of
`DoseRange`. Exact amounts, intervals, open bounds and unparsed wording stay as
published, together with route, formulation, material basis, population limits,
sources, observations, reported distributions, uncertainty and nullable
calculation eligibility. Provisional human bands and fatal bands must remain
explicitly excluded from calculation. No reference band enters `dose_ranges`,
duration or pharmacokinetic inputs, logger defaults, equivalence or activity
models. The prose passes leave this hash-bound evidence unchanged.

Run `python3 pipeline/build/tests/test_drug_community_dose_references.py` for
the reference import, validation, refresh, deduplication and calculator-isolation
regressions. Native `WikiDoseReference` tests cover the reader and detail card.
An older bundled database without this table or reference rows keeps the card
hidden. The implementation and fixture tests can be reviewed independently of
a data release. To populate a shipped app, the data maintainer must refresh the
source snapshot, rebuild the complete database with the external extracts, and
publish its matching database and manifest through the release process above.

drug.community's dose ladders are real ranges and keep their overall rank,
directly beneath dose.wiki. dose.wiki leads the community sources: only its
expert-reviewed articles contribute numbers, and a defect reported there is
corrected upstream within days. The adjudicator's outlier rates are biased
toward any source PsychonautWiki's copies agree with, so they rank sources only
loosely — on contested dose cells dose.wiki is the odd one out in 10%,
drug.community in 16%.

The dose resolvers also order `dose_context = 'therapeutic'` rows after every
recreational or unknown row in the same partition, whatever the source rank: a
therapeutic ladder beside a logged recreational dose reads as medical advice.

## Gates and corrections

The source order decides which claim shows when sources disagree. Two more
mechanisms decide what a claim may say at all, and both leave a record.

**Dose gates** (`build/dose_gates.py`, run after every source has ingested).
A row is deleted when it fails:

- a **class ceiling** from `data/curated/dose-class-gates.json` — for a class
  context whose members are dosed in micrograms (fentanyls, nitazenes), any
  tier above the stated mass is a unit slip or a copied error, unless the row
  carries a citation or comes from an exempt source. The ceiling itself is
  cited, and a member the class premise does not hold for is named in
  `exempt_substances` with its own source rather than the ceiling being raised:
  clonitazene is the case that forced it — it is the one circulating nitazene
  given to humans by mouth in tens of milligrams, so a milligram-scale ladder
  for it is in range;
- the **absorption floor** — a phase under one minute on a route that has to
  absorb through a membrane (oral, sublingual, buccal, rectal, transdermal,
  insufflation) is a units error whatever the source;
- a **toxic floor** from `data/curated/toxic-dose-floors.json` — an uncited
  threshold, light, common or strong tier at or above a cited human dose with
  fatal or severe toxicity. Every floor quotes its source; never add one from
  memory or from another ladder;
- the **cross-source outlier** rule — an uncited row whose common midpoint is
  ≥ 10× (or ≤ 0.1×) the median of at least three other sources for the same
  substance, route, dosing context and isomer;
- the **foreign-script** rule — a shipped text cell holding letters of a script
  no source writes in ("10ጰ min") is dropped, never repaired.

Two ingest refusals join the same report: a PIHKAL/TIHKAL DOSAGE clause that is a
no-activity bound ("greater than 60 mg", `dose_gates.shulgin_dosage_verdict`;
the collector carries the clause as `dosageText`), and the tag ceilings of
`_CLASS_DOSE_CEILING_MG`. Upstream values the build could not read, or read only
in part, are listed in `data/snapshots/unparsed-upstream.json` and counted in the
build report.

Every deletion goes to `data/snapshots/dose-gate-report.md` with the rule and
the values, and the same rows as JSON beside it. Per-row exceptions with their
evidence stay in `data/curated/dose-source-exceptions.json`; the gate is for the
class of error, the exception for the row the literature settles. An exception
that suppresses nothing fails the build.

**Every override says what it rests on.** A suppressed ladder is invisible once
applied — it looks exactly like a ladder that was never scraped — so each entry
in `dose-source-exceptions.json`, `dose-class-gates.json`,
`substance-flags.json`, `removed-substances.json` and the two duration constants
in `build/sqlite.py` carries either a `citation` (PMID, DOI, ISBN, label set id,
PubChem CID, CAS, trial id or a PIHKAL/TIHKAL entry) for the fact its prose
asserts, or an explicit `reason_only` sentence saying why no source can settle
it. `build/tests/test_exception_sourcing.py` enforces that, and holds the
reason-only entries to the shrink-only list in
`build/tests/reason-only-baseline.json`: a new uncited override fails, and so
does a baseline line that has since been sourced or deleted. An override that
cannot be justified is deleted, which is a data change with a diff — never
weakened into passing.

**Identity corrections.** `apply_identifier_reconciliation` applies the PubChem
snapshot and the hand-verified `identifier-corrections-manual.json`; then
`Build.apply_dosewiki_identity_corrections` lets dose.wiki's consistent chemistry
overwrite any joined row that still contradicts itself (see the dose.wiki table
above). The build report's *Identifier corrections* section lists every column
written, with the rule.

**Telling the source.** `audit/upstream_report.py <source>` turns all of the
above into one Markdown file per source under `Specs/evidence/upstream-reports/`
(gitignored): section A is what the source's own data says about itself,
section B is every value the independent sources contradict (from the
adjudicator, only where this source's value scores highest in the cell), section
C is what Piru refuses and why. Run the adjudicator first; the report refuses a
`cells.jsonl` older than the built DB.

## Row citations

A row carries its citation in `citation_id`, normally from the input that wrote
it (an enrichment block's `reference`, a curated file's `halfLifeSource`). A row
whose input names no source gets one through
`data/curated/row-citations.json`: one entry per row, applied by
`build/row_citations.py` after every other row is written, and reported in the
build report's *Row citations* section.

An entry names its row by identity, never by rowid:

| field | what it holds |
|---|---|
| `table`, `substance`, `source` | the table, the canonical name after every merge, the row's source slug |
| `match` | further columns of that table, compared with `IS` (so `null` matches `NULL`) |
| `claim_sha1` | `row_citations.claim_sha1()` of the row's prose column (`CLAIM_COLUMNS`); required on those tables |
| `ref` | `doi:…`, `pmid:…` or `https://…`, parsed by the build's own `parse_reference` |
| `title`, `accessed`, `via`, `evidence` | label for a URL, date checked, the pass that proposed it, what it checked |

The claim hash is what keeps a citation honest after an edit: when the row's
sentence changes, the entry stops matching. `build/tests/test_row_citations.py`
fails on any entry that matches no row, several rows, or a row citing something
else, so a stale entry is re-checked rather than silently re-attached. The same
test is the **uncited ratchet**: it counts uncited `piru-curated` and
`peer-review-primary` rows per table against `build/tests/uncited-baseline.json`
and fails when one rises. After a pass lowers a count, run it with
`--write-baseline`.

Passes that write entries (each re-runnable; a re-run that finds nothing new
leaves an empty diff):

- **`audit/source_consulted_references.py`** (`via: references_consulted`). An
  enrichment record lists the papers it was written from in
  `references_consulted`. A paper is attached to one of that record's uncited
  rows only when its title or abstract names the substance by its own name (no
  analog containment) **and** names the row's key term — the gene, enzyme,
  target, co-drug or modality, or for a signalling paragraph a target the
  paragraph names — in the abstract or in a full-text paragraph that also names
  the substance. Rows carrying a number are skipped: their citation must contain
  the number (`citation_sourcing.py`).
- **`audit/source_dailymed_mechanisms.py`** (`via: dailymed-ndc`). A MedTAP
  mechanism line cites the DailyMed label its record's NDC resolves to, when the
  label's title states the substance as whole words, its page resolves, and its §12.1 holds at least half of
  the line's content words. Responses are cached in
  `data/sources/dailymed-labels.json`.

- **`audit/source_with_haiku.py`** (`via: haiku-assisted <date>`). Retrieval
  is deterministic: the substance's Wikipedia article (via its InChIKey's
  Wikidata sitelink, pinned to a revision), the DailyMed labels the DB already
  cites for it, and up to three Europe PMC review abstracts for the row's key
  term. Claude Haiku only picks a verbatim quote from those passages, or says
  `not_found`. A quote lands only when it occurs in the passage, the document
  is about the substance (InChIKey, title/redirect, whole-word label
  ingredient, or the abstract naming it), the quote names the row's key term,
  and, for a half-life, the quote holds the row's number. It also writes
  `interaction-rules.json` rule `citation`s (with `citationEvidence`) and
  curated `halfLifeSource`s (with `halfLifeEvidence`). Pages and answers are
  cached outside the repo (`$PIRU_SOURCING_CACHE`), so a re-run is free.

Any new pass adds its name to `row_citations.VIA`. After a pass writes, rebuild,
then run `audit/verify_citations.py` (network) so the new identifiers enter the
verify cache the offline gate reads.

## Researching a claim

A curated number has to come from somewhere a later reader can check, and a
citation that resolves is not yet a citation that supports the claim. The order:

1. **Identify the paper** — PubMed/OpenAlex/ChEMBL MCP tools, or a DOI you have.
2. **Read the full text.** Fetched papers belong in a cache **outside this
   repo** — it is public, and an open-access license permits reading a paper,
   not vendoring it into someone else's git history. Nothing here reads that
   cache, so its location is yours to choose.
3. **Check the claim against the text** — grep the paper for the number itself.
4. **Record it** in `data/curated/substances/<slug>.json`, then rebuild.
5. **Gate it** — `audit/verify_citations.py --gate`.

`audit/cited_identifiers.py` emits the identifiers this database cites,
most-cited first, so a bounded run covers the papers the most rows depend on:

```bash
pipeline/audit/cited_identifiers.py            # every DOI/PMID cited
pipeline/audit/cited_identifiers.py --limit 50 # the 50 most-cited
```

Pipe that into whatever fetches full text for you.

### Paper cache requirements

A fetcher should accept DOI, PMID, PMCID, or arXiv identifiers; retrieve available full text; and produce searchable text with tables preserved. Store papers outside this repository. Support metadata lookup, identifier batches, cache hits, and claim anchors that can be checked against the stored text.

**Do not cite a number from a paper nobody read.** Request inaccessible papers through a library. An unresolved identifier needs investigation; `audit/verify_citations.py` checks registry resolution and topicality.

</details>

## Notes

- Scripts resolve paths from `pipeline/__file__`; location overrides are command-line arguments.
