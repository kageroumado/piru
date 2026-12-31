# Piru

Piru puts doses, timestamped notes and estimated drug-level curves on one timeline. Its offline substance reference shows where each field comes from and lets you choose which sources take priority.

<a href="https://kagerou.glass/get/piru/ios?from=readme"><img src=".github/download-iphone.svg" alt="Get Piru for iPhone on the App Store" width="270" height="60"></a>
<a href="https://kagerou.glass/get/piru/mac?from=readme"><img src=".github/download-mac.svg" alt="Download Piru for Mac" width="270" height="60"></a>
<a href="https://kagerou.glass/get/piru/android?from=readme"><img src=".github/download-android.svg" alt="Download Piru for Android" width="270" height="60"></a>
<a href="https://discord.gg/hbpMZhPSdx"><img src=".github/discord.svg" alt="Join Discord" width="270" height="60"></a>
<a href="https://kagerou.glass/refill/?from=piru-readme"><img src=".github/support.svg" alt="Support Piru" width="270" height="60"></a>

> Piru is not medical advice. Its models are estimates.

<img src=".github/piru-journal.png" alt="Doses on the journal timeline" width="290"> <img src=".github/piru-session.png" alt="A session with doses and notes" width="290">

## Highlights

- Compare doses and session notes with estimated drug levels on one timeline.
- Import journals from PsychonautWiki Journal, DrugsPRO, psylogs.substance.wiki, and other apps that export in those formats.
- Official collaboration with [dose.wiki](https://dose.wiki/about), with its substance data available in the app.
- Inspect the sources behind each substance field and choose their priority.
- Keep the journal on your device, with exports and encrypted backups.
- Sync it between your devices or share it with someone, end-to-end encrypted and with no account.

<details>
<summary>Full feature list</summary>

- Doses, tablet strengths, daily routines, and reminders.
- Timestamped session notes with mood, intensity, and effects.
- Offline substance reference, source comparison, and custom substances.
- Interaction checks, estimated drug-level curves, and effect estimates.
- Medication calendar, supply tracking, and usage history.
- Sync between your devices and sharing with people you choose, through an [open-source relay](https://github.com/kageroumado/piru-relay) that cannot read your journal. Use ours, or run your own and choose it in Settings.
- App Lock, a decoy journal, and several profiles on one device.
- Record exports, session reports, and encrypted backups.
- Apple Health heart rate and blood pressure on iPhone, with permission.
- Apple Watch logging, Digital Crown dose entry, and complications.
- Shortcuts and Siri actions, and `piru://` links.
- English, Simplified and Traditional Chinese, Spanish, Japanese, Korean, French, Brazilian Portuguese, Russian, and Turkish.
- iPhone, iPad, Android, and Mac apps; [Android feature scope](android/README.md#scope).

</details>

## Automation

Piru adds eighteen actions to the Shortcuts app and Siri:

- **Logging:** Log Dose, Start Dose Log, Add Session Note, Save Session Note
- **Reading:** Get Active State, Get Recent Sessions, Get Tolerance, Get Insights Summary, Get Piru Brief, Look Up Substance, Check Interactions
- **Inventory:** Restock Inventory, Restock All Inventory
- **Your data:** Back Up Piru, Import Into Piru, Export Piru Journal, Switch Journal
- **Navigation:** Open Screen

**Import Into Piru** takes a Piru backup, a PsychonautWiki Journal export or a CSV or TSV spreadsheet. Merge adds the file's entries and skips every dose the journal already holds, so a shortcut can import the same export every day; Replace deletes the journal first, after you confirm. **Export Piru Journal** hands a shortcut the journal as a Piru backup, a PsychonautWiki Journal file or a CSV, unencrypted.

Two of them are for an automation that already knows what was taken. **Log Dose** saves straight to the journal and answers with the entry's id. **Start Dose Log** opens the quick log with the dose staged, and nothing is saved until you tap Log. Both take a substance (a brand like *Concerta* stays on the dose as its product), and optionally an amount, unit, route, time, meal, notes and tags.

The same prefill works as a URL from any app, always for review:

```
piru://quicklog?substance=Concerta&amount=27&unit=mg&route=oral&time=2026-10-18T09:30:00Z&meal=empty&notes=late&tags=work
```

`time` is ISO 8601 or epoch seconds; `meal` is `empty`, `light` or `full`.

## Notes

- iOS/watchOS/macOS 27+; Android 9+ on 64-bit ARM. Mac needs Apple silicon. Apple Watch comes with the iPhone app.
- Android updates: add this repository to [Obtainium](https://github.com/ImranR98/Obtainium), filtering releases by `android-`.
- [Website](https://piruapp.com/) · [Bug reports](BUG-REPORTS.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Sync relay](https://github.com/kageroumado/piru-relay) · [简体中文](README.zh-Hans.md).

<details>
<summary>Credits and data sources</summary>

Piru’s name and capsule mascot come from its original author, [pharmacykitty](https://github.com/pharmacykitty). [kageroumado](https://github.com/kageroumado) continues the project.

The library draws on [substance.wiki](https://substance.wiki) and its
[SubFxOnEx](https://github.com/Di-lemma/SubFxOnEx) ontology (LGPL-2.1),
[PsychonautWiki](https://psychonautwiki.org) (CC BY-SA 4.0), [FreeOD Wiki](https://freeodwiki.org)
(CC BY-SA 4.0), [dose.wiki](https://dose.wiki) (CC0 1.0), [TripSit](https://tripsit.me),
[DailyMed](https://dailymed.nlm.nih.gov), [PubChem](https://pubchem.ncbi.nlm.nih.gov),
[Wikidata](https://www.wikidata.org), and the peer-reviewed literature cited in the app.

</details>
