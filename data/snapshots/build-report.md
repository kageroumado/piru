# Piru SQLite build report

Built 2026-12-25.5 → `Piru/Data/piru-substances.sqlite` (42,541,056 bytes, sha256 `f0adb4ae8a5b61652566a793a6e36fa7611bb913c53f74427cefd785d78a8f6c`)

## Row counts

| Table | Rows |
|---|---|
| substances | 2,272 |
| aliases | 21,765 |
| sources | 32 |
| source_field_priority | 3 |
| citations | 3,218 |
| categories | 2,421 |
| tags | 7,164 |
| dose_ranges | 2,691 |
| durations | 10,019 |
| drug_community_timelines | 917 |
| drug_community_dose_references | 465 |
| nervewing_articles | 240 |
| nervewing_substance_reports | 595 |
| nervewing_substance_estimates | 221 |
| half_lives | 717 |
| mechanisms_summary | 1,254 |
| effects | 2,952 |
| subjective_effects | 24,216 |
| subjective_effect_concepts | 506 |
| subjective_effect_concept_aliases | 1,178 |
| tolerance | 0 |
| diazepam_equivalents | 32 |
| bindings | 1,477 |
| functional_assays | 178 |
| biased_agonism | 23 |
| receptor_oligomers | 8 |
| downstream_signalling | 677 |
| neuroimaging | 52 |
| pk_routes | 436 |
| concentration_effects | 25 |
| metabolism | 562 |
| drug_interactions_pk | 205 |
| pharmacogenetics | 246 |
| off_targets | 209 |
| class_contexts | 50 |
| substance_classes | 676 |
| class_warnings | 5 |
| class_warning_exclusions | 8 |
| molecule_shapes | 1,486 |
| class_reference_compounds | 40 |
| class_representatives | 7 |
| substance_flags | 47 |
| regional_names | 6 |
| localized_names | 9,012 |
| opioid_mme | 11 |
| interaction_rules | 102 |
| substance_interaction_classes | 263 |
| category_interaction_classes | 29 |
| category_mechanisms | 92 |
| category_mechanism_bindings | 2 |
| model_overrides | 51 |
| model_alias | 66 |
| tolerance_modulation | 0 |
| enzyme_modulators | 12 |
| combination_metabolites | 2 |
| tag_enzyme_interactions | 210 |
| pharmacology_matchers | 52 |
| withdrawal_timing_bands | 3 |
| withdrawal_acting_class | 9 |
| taper_interventions | 16 |
| by_volume_dosing | 3 |
| drink_presets | 11 |
| zero_order_kinetics | 1 |
| food_effects | 16 |
| saturable_kinetics | 6 |
| bioavailability_by_dose | 10 |
| attenuation_bands | 1 |
| coded_products | 15,905 |
| product_codes | 104,211 |
| substance_atc | 2,266 |
| substance_regulatory | 22,613 |
| combination_products | 777 |
| combination_components | 1,709 |
| combination_product_aliases | 1,999 |
| enzyme_transporter_roles | 396 |
| pd_risk_profiles | 302 |
| pd_interaction_rules | 20 |
| pair_interaction_overrides | 12 |
| common_medications_by_country | 462 |

## Identifier corrections

Identifier columns a source was allowed to overwrite because the stored row contradicted itself (`dosewiki_identity_corrections` in `pipeline/build/sqlite.py`).

| substance | column | rule | was | now |
|---|---|---|---|---|
| 1D-LSD | smiles | smiles_regains_stereo | `CCN(CC)C(=O)C1CN(C)C2Cc3cn(C(=O)C4(C)CCC4C)c4cccc(C2=C1)c34` | `CC1(C(CC1)C)C(=O)N1C=C2C[C@H]3N(C[C@@H](C=C3C=3C=CC=C1C32)C(=O)N(CC)CC)C` |
| 1P-LSD | inchikey | key_from_own_smiles | `JSMQOVGXBIDBIE-UHFFFAOYSA-N` | `JSMQOVGXBIDBIE-OXQOHEQNSA-N` |
| 4-EMC | inchikey | key_from_own_smiles | `FUYPDKFWOHBUFT-VIFPVBQESA-N` | `FUYPDKFWOHBUFT-UHFFFAOYSA-N` |
| Buprenorphine | smiles | smiles_regains_stereo | `COC12CCC3(CC1C(C)(O)C(C)(C)C)C1Cc4ccc(O)c5OC2C3(CCN1CC1CC1)c45` | `CO[C@]12CC[C@@]3(C[C@@H]1[C@](C)(O)C(C)(C)C)[C@H]1CC4=C5C(O[C@@H]2[C@@]35CCN1CC1CC1)=C(O)C=C4` |
| ETH-LAD | inchikey | key_from_own_smiles | `MYNOUXJLOHVSMQ-UHFFFAOYSA-N` | `MYNOUXJLOHVSMQ-DNVCBOLYSA-N` |
| 1P-ETH-LAD | smiles | smiles_regains_stereo | `CCN(CC)C(=O)C1CN(CC)C2Cc3cn(C(=O)CC)c4cccc(C2=C1)c34` | `CCN1C[C@@H](C=C2[C@H]1Cc1cn(c3c1c2ccc3)C(=O)CC)C(=O)N(CC)CC` |
| 3,4-CTMP | inchikey | key_from_own_smiles | `JUKMAYKVHWKRKY-CHWSQXEVSA-N` | `JUKMAYKVHWKRKY-UHFFFAOYSA-N` |
| Amfecloral | inchikey | key_from_own_smiles | `VBZDETYCYXPOAK-OVCLIPMQSA-N` | `VBZDETYCYXPOAK-UHFFFAOYSA-N` |
| Dextropropoxyphene | smiles | smiles_regains_stereo | `CCC(=O)OC(Cc1ccccc1)(C(C)CN(C)C)c1ccccc1` | `CCC(=O)O[C@@](CC1=CC=CC=C1)([C@H](C)CN(C)C)C1=CC=CC=C1` |
| Dihydrocodeine | smiles | smiles_regains_stereo | `COc1ccc2CC3N(C)CCC45C3CCC(O)C5Oc1c24` | `[H][C@@]12OC3=C4C(C[C@H]5N(C)CC[C@@]14[C@@]5([H])CC[C@@H]2O)=CC=C3OC` |
| Ethylmorphine | smiles | smiles_regains_stereo | `CCOc1ccc2CC3N(C)CCC45C3C=CC(O)C5Oc1c24` | `CCOc1ccc2c3c1O[C@@H]1[C@@]43CCN([C@H](C2)[C@@H]4C=C[C@@H]1O)C` |
| LSA | inchikey | key_from_own_smiles | `GENAHGKEFJLNJB-UHFFFAOYSA-N` | `GENAHGKEFJLNJB-QMTHXVAHSA-N` |
| Meclonazepam | inchikey | key_from_own_smiles | `LMUVYJCAFWGNSY-UHFFFAOYSA-N` | `LMUVYJCAFWGNSY-VIFPVBQESA-N` |
| Nicomorphine | smiles | smiles_regains_stereo | `O=C(OC1C=CC2C3Cc4ccc(OC(=O)c5cccnc5)c5OC1C2(CCN3C)c45)c1cccnc1` | `CN1CC[C@]23[C@@H]4[C@H]1CC5=C2C(=C(C=C5)OC(=O)C6=CN=CC=C6)O[C@H]3[C@H](C=C4)OC(=O)C7=CN=CC=C7` |
| Nitemazepam | smiles | freebase_replaces_salt | `O=N(=O)c1ccc2N(C)C(=O)C(O)N=C(c3ccccc3)c2c1.[H+]` | `CN1C2=C(C=C(C=C2)[N+](=O)[O-])C(=NC(C1=O)O)C3=CC=CC=C3` |
| Nitemazepam | inchikey | freebase_replaces_salt | `QRWVNMAJJIQCEG-UHFFFAOYSA-O` | `QRWVNMAJJIQCEG-UHFFFAOYSA-N` |
| Nitemazepam | formula | freebase_replaces_salt | `` | `` |
| Proscaline | inchikey | key_from_own_smiles | `HYWLMSUAZVDUFW-UHFFFAOYSA-O` | `HYWLMSUAZVDUFW-UHFFFAOYSA-N` |
| Thiopropamine | smiles | freebase_replaces_salt | `[Cl-].CC(N)Cc1cccs1.[H+]` | `CC(CC1=CC=CS1)N` |
| Thiopropamine | inchikey | freebase_replaces_salt | `MJRDCJBNRNAXIK-UHFFFAOYSA-N` | `NYVQQTOGYLBBDQ-UHFFFAOYSA-N` |
| Thiopropamine | formula | freebase_replaces_salt | `` | `` |
| Desomorphine | smiles | smiles_regains_stereo | `CN1CCC23C4CCCC3C1Cc1ccc(O)c(O4)c12` | `CN1CC[C@@]23[C@@H]4[C@H]1Cc1c3c(O[C@H]2CCC4)c(cc1)O` |

## Dose gates

98 row(s) deleted by `pipeline/build/dose_gates.py`; the rows are in `data/snapshots/dose-gate-report.md`.

## Row citations

534 row(s) cited from `data/curated/row-citations.json`; 0 entries not applied.

## Upstream values the build could not read

520 dose or duration value(s) refused, or read only in part; each is listed in `data/snapshots/unparsed-upstream.json` for reporting upstream (`pipeline/audit/upstream_report.py`).

| source | reason | values |
|---|---|---|
| dosewiki | dose_ranges_duplicate_dropped | 4 |
| dosewiki | dropped_regressed_tiers | 1 |
| dosewiki | dropped_unquantified_unit | 1 |
| dosewiki | duration_afterglow_implausible | 5 |
| dosewiki | duration_profile_contradictory | 2 |
| dosewiki | stage_unit_unknown_or_half_open | 11 |
| drug.community | degenerate_after_unreadable_tiers | 7 |
| drug.community | dose_ranges_duplicate_dropped | 10 |
| drug.community | dropped_ambiguous_unit | 3 |
| drug.community | dropped_regressed_tiers | 4 |
| drug.community | duration_afterglow_implausible | 3 |
| drug.community | duration_profile_contradictory | 4 |
| drug.community | extra_numbers_ignored | 14 |
| drug.community | foreign_characters | 5 |
| drug.community | no_activity_reported | 1 |
| drug.community | range_in_single_value_tier | 368 |
| drug.community | unparsed | 15 |
| freeodwiki | dropped_inverted_tiers | 7 |
| freeodwiki | dropped_regressed_tiers | 2 |
| freeodwiki | duration_afterglow_implausible | 5 |
| freeodwiki | duration_onset_impossible | 2 |
| freeodwiki | duration_profile_contradictory | 9 |
| psychonautwiki | dropped_inverted_tiers | 1 |
| psychonautwiki | dropped_regressed_tiers | 2 |
| psychonautwiki | duration_afterglow_implausible | 5 |
| psychonautwiki | duration_onset_impossible | 1 |
| psychonautwiki | duration_profile_contradictory | 6 |
| tripsit | dose_ranges_duplicate_dropped | 7 |
| tripsit | dropped_daily_unit | 1 |
| tripsit | dropped_inverted_tiers | 5 |
| tripsit | dropped_regressed_tiers | 4 |
| tripsit | dropped_unquantified_unit | 1 |
| tripsit | duration_afterglow_implausible | 3 |
| tripsit | duration_onset_impossible | 1 |

## Per-source coverage

| Source | Dose ranges | Bindings | Categories | Tags |
|---|---|---|---|---|
| piru-curated | 157 | 457 | 657 | 2,351 |
| peer-review-primary | 0 | 1,008 | 0 | 1,578 |
| dosewiki | 292 | 12 | 0 | 0 |
| drug.community | 785 | 0 | 0 | 151 |
| psychonautwiki | 376 | 0 | 63 | 316 |
| tripsit | 573 | 0 | 409 | 1,267 |
| dailymed | 0 | 0 | 0 | 0 |
| erowid-pihkal | 93 | 0 | 165 | 430 |
| erowid-tihkal | 37 | 0 | 47 | 119 |
| pdsp | 0 | 0 | 0 | 0 |
| pubchem | 0 | 0 | 0 | 0 |
| wikidata | 0 | 0 | 95 | 340 |
| dea-orange-book | 0 | 0 | 0 | 0 |
| pyrls | 0 | 0 | 106 | 612 |
| medtap | 0 | 0 | 0 | 0 |
| benzos-cited | 0 | 0 | 0 | 0 |
| nps-datahub | 0 | 0 | 0 | 0 |
| freeodwiki | 378 | 0 | 45 | 0 |
| fda-gsrs | 0 | 0 | 568 | 0 |
| openfda-ndc | 0 | 0 | 261 | 0 |
| openfda-moa | 0 | 0 | 0 | 0 |
| fda-ddi-table | 0 | 0 | 0 | 0 |
| cpic | 0 | 0 | 0 | 0 |
| juriscription | 0 | 0 | 5 | 0 |
| ansm-bdpm | 0 | 0 | 0 | 0 |
| health-canada-dpd | 0 | 0 | 0 | 0 |
| aemps-cima | 0 | 0 | 0 | 0 |
| anvisa | 0 | 0 | 0 | 0 |
| tfda | 0 | 0 | 0 | 0 |
| mhlw-nhi | 0 | 0 | 0 | 0 |
| kiesel-2018 | 0 | 0 | 0 | 0 |
| nervewing | 0 | 0 | 0 | 0 |